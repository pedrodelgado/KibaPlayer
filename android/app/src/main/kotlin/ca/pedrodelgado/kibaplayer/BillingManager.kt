package ca.pedrodelgado.kibaplayer

import android.app.Activity
import android.content.Context
import android.util.Base64
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

internal class BillingManager(private val activity: Activity, messenger: BinaryMessenger) {
    data class State(
        val pro: Boolean = false,
        val price: String? = null,
        val busy: Boolean = false,
        val pending: Boolean = false,
        val message: String? = null,
    ) {
        fun toMap() = mapOf("pro" to pro, "price" to price, "busy" to busy, "pending" to pending, "message" to message)
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val prefs = activity.getSharedPreferences("play_billing", Context.MODE_PRIVATE)
    private val key = runCatching {
        KeyFactory.getInstance("RSA").generatePublic(
            X509EncodedKeySpec(Base64.decode(BuildConfig.PLAY_BILLING_PUBLIC_KEY, Base64.DEFAULT)),
        )
    }.getOrNull()
    private val mutableState = MutableStateFlow(State(pro = cachedPurchase()?.let(::ownsPro) == true))
    val state = mutableState.asStateFlow()
    private val methods = MethodChannel(messenger, "kibaplayer/billing")
    private val events = EventChannel(messenger, "kibaplayer/billing/events")
    private var eventJob: Job? = null
    private var connecting = false
    private var purchaseFlowOpen = false
    private var revision = 0
    private val acknowledging = mutableSetOf<String>()
    private var product: ProductDetails? = null
    private var offer: ProductDetails.OneTimePurchaseOfferDetails? = null

    private val client = BillingClient.newBuilder(activity.applicationContext)
        .setListener { result, purchases ->
            scope.launch { onPurchaseUpdate(result, purchases.orEmpty()) }
        }
        .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
        .enableAutoServiceReconnection()
        .build()

    init {
        events.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                eventJob?.cancel()
                eventJob = scope.launch { state.collect { sink.success(it.toMap()) } }
                refresh()
            }

            override fun onCancel(arguments: Any?) {
                eventJob?.cancel()
                eventJob = null
            }
        })
        methods.setMethodCallHandler { call, result ->
            when (call.method) {
                "buy" -> { buy(); result.success(null) }
                "restore" -> { refresh(showResult = true); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    fun onResume() {
        if (eventJob == null) return
        // Re-query on return from Play even if the purchase callback was missed.
        purchaseFlowOpen = false
        refresh()
    }

    private fun refresh(showResult: Boolean = false) {
        if (key == null) {
            mutableState.update { it.copy(message = "Google Play billing is unavailable in this build.") }
            return
        }
        if (connecting || purchaseFlowOpen) return
        val requestRevision = ++revision
        mutableState.update { it.copy(busy = true, message = null) }
        if (client.isReady) {
            queryPurchases(requestRevision, showResult)
            queryProduct()
            return
        }
        connecting = true
        client.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(result: BillingResult) {
                scope.launch {
                    connecting = false
                    if (result.responseCode == BillingClient.BillingResponseCode.OK) {
                        queryPurchases(requestRevision, showResult)
                        queryProduct()
                    } else {
                        mutableState.update { it.copy(busy = false, message = "Could not connect to Google Play.") }
                    }
                }
            }

            override fun onBillingServiceDisconnected() = Unit
        })
    }

    private fun queryPurchases(requestRevision: Int, showResult: Boolean) {
        val params = QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.INAPP).build()
        client.queryPurchasesAsync(params) { result, purchases ->
            scope.launch {
                if (requestRevision != revision) return@launch
                if (result.responseCode == BillingClient.BillingResponseCode.OK) {
                    applyPurchases(purchases, authoritative = true)
                    if (showResult && !state.value.pro && !state.value.pending && state.value.message == null) {
                        mutableState.update { it.copy(message = "No Pro purchase found for this Google Play account.") }
                    }
                } else {
                    mutableState.update { it.copy(busy = false, message = "Could not check purchases. Try again.") }
                }
            }
        }
    }

    private fun queryProduct() {
        val item = QueryProductDetailsParams.Product.newBuilder()
            .setProductId(PRODUCT_ID).setProductType(BillingClient.ProductType.INAPP).build()
        val params = QueryProductDetailsParams.newBuilder().setProductList(listOf(item)).build()
        client.queryProductDetailsAsync(params) { result, details ->
            scope.launch {
                product = if (result.responseCode == BillingClient.BillingResponseCode.OK) {
                    details.productDetailsList.firstOrNull()
                } else null
                offer = product?.oneTimePurchaseOfferDetailsList?.firstOrNull {
                    it.offerId == null && !it.offerToken.isNullOrEmpty()
                }
                mutableState.update { it.copy(price = offer?.formattedPrice) }
            }
        }
    }

    private fun buy() {
        if (key == null || state.value.pro || state.value.busy || state.value.pending) return
        val details = product ?: return
        val offerToken = offer?.offerToken ?: return
        val item = BillingFlowParams.ProductDetailsParams.newBuilder()
            .setProductDetails(details).setOfferToken(offerToken).build()
        val params = BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(item)).build()
        purchaseFlowOpen = true
        mutableState.update { it.copy(busy = true, message = null) }
        val result = client.launchBillingFlow(activity, params)
        if (result.responseCode != BillingClient.BillingResponseCode.OK) onPurchaseUpdate(result, emptyList())
    }

    private fun onPurchaseUpdate(result: BillingResult, purchases: List<Purchase>) {
        purchaseFlowOpen = false
        revision++
        when (result.responseCode) {
            BillingClient.BillingResponseCode.OK -> applyPurchases(purchases, authoritative = false)
            BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> refresh(showResult = true)
            BillingClient.BillingResponseCode.USER_CANCELED -> mutableState.update { it.copy(busy = false) }
            else -> mutableState.update { it.copy(busy = false, message = "Google Play could not complete the purchase.") }
        }
    }

    private fun applyPurchases(purchases: List<Purchase>, authoritative: Boolean) {
        val matching = purchases.filter { PRODUCT_ID in it.products }
        val owned = matching.firstOrNull(::ownsPro)
        val pending = matching.any { it.purchaseState == Purchase.PurchaseState.PENDING }
        if (owned != null) {
            prefs.edit().putString("receipt", owned.originalJson).putString("signature", owned.signature).apply()
        } else if (authoritative) {
            prefs.edit().remove("receipt").remove("signature").apply()
        }
        mutableState.update {
            val pro = owned != null || (!authoritative && it.pro)
            it.copy(
                pro = pro,
                busy = false,
                pending = !pro && pending,
                message = if (matching.any { p -> p.purchaseState == Purchase.PurchaseState.PURCHASED } &&
                    owned == null) "Could not verify the Pro purchase." else null,
            )
        }
        if (owned != null && !owned.isAcknowledged && acknowledging.add(owned.purchaseToken)) {
            val params = AcknowledgePurchaseParams.newBuilder().setPurchaseToken(owned.purchaseToken).build()
            client.acknowledgePurchase(params) {
                scope.launch { acknowledging.remove(owned.purchaseToken) }
            }
        }
    }

    private fun cachedPurchase(): Purchase? {
        val receipt = prefs.getString("receipt", null) ?: return null
        val signature = prefs.getString("signature", null) ?: return null
        return runCatching { Purchase(receipt, signature) }.getOrNull()
    }

    private fun ownsPro(purchase: Purchase): Boolean {
        val publicKey = key ?: return false
        if (purchase.purchaseState != Purchase.PurchaseState.PURCHASED || PRODUCT_ID !in purchase.products ||
            purchase.packageName != activity.packageName) return false
        return runCatching {
            Signature.getInstance("SHA1withRSA").run {
                initVerify(publicKey)
                update(purchase.originalJson.toByteArray(Charsets.UTF_8))
                verify(Base64.decode(purchase.signature, Base64.DEFAULT))
            }
        }.getOrDefault(false)
    }

    fun dispose() {
        events.setStreamHandler(null)
        methods.setMethodCallHandler(null)
        scope.cancel()
        client.endConnection()
    }

    companion object {
        const val PRODUCT_ID = "kibaplayer_pro"
    }
}
