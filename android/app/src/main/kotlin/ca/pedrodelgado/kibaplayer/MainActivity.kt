package ca.pedrodelgado.kibaplayer

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Parcelable
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Receives streams from IPTV apps and hands them to the Flutter player.
 *
 * Understands the MX Player intent extras (title, position, headers, subs, return_result)
 * and the common VLC ones, and answers with an MX Player style result so the calling
 * app can remember where you stopped watching.
 */
class MainActivity : FlutterActivity() {

    private var channel: MethodChannel? = null
    private var exo: ExoController? = null
    private var billing: BillingManager? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        billing = BillingManager(this, flutterEngine.dartExecutor.binaryMessenger)
        exo = ExoController(applicationContext, flutterEngine.dartExecutor.binaryMessenger, flutterEngine.renderer)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getLaunchRequest" -> result.success(launchRequest(intent))
                    "deviceInfo" -> result.success(deviceInfo())
                    "finish" -> {
                        val position = (call.argument<Number>("position") ?: 0).toInt()
                        val duration = (call.argument<Number>("duration") ?: 0).toInt()
                        val completed = call.argument<Boolean>("completed") ?: false
                        finishWithResult(position, duration, completed)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        billing?.dispose()
        billing = null
        exo?.dispose()
        exo = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        billing?.onResume()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        channel?.invokeMethod("newLaunchRequest", launchRequest(intent))
    }

    private fun finishWithResult(position: Int, duration: Int, completed: Boolean) {
        val data = Intent(RESULT_ACTION).apply {
            putExtra("end_by", if (completed) "playback_completion" else "user")
            putExtra("position", position)
            putExtra("duration", duration)
            // VLC style keys, read by some IPTV apps.
            putExtra("extra_position", position.toLong())
            putExtra("extra_duration", duration.toLong())
        }
        setResult(Activity.RESULT_OK, data)
        finish()
    }

    /** Turns the incoming intent into a plain map for Dart, or null if it holds no stream. */
    private fun launchRequest(intent: Intent?): Map<String, Any?>? {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return null
        val uri = intent.data ?: return null
        val extras = intent.extras ?: Bundle()

        val title = extras.getString("title")
            ?: extras.getString("itemTitle")
            ?: extras.getString(Intent.EXTRA_TITLE)

        val position = when {
            extras.containsKey("position") -> numberExtra(extras, "position")
            extras.containsKey("extra_position") -> numberExtra(extras, "extra_position")
            else -> 0L
        }

        // MX Player: String[] of alternating header names and values.
        val headers = mutableMapOf<String, String>()
        extras.getStringArray("headers")?.let { arr ->
            var i = 0
            while (i + 1 < arr.size) {
                headers[arr[i]] = arr[i + 1]
                i += 2
            }
        }
        extras.getString("User-Agent")?.let { headers["User-Agent"] = it }
        extras.getString("user_agent")?.let { headers["User-Agent"] = it }

        val subtitleUris = mutableListOf<String>()
        uriArrayExtra(extras, "subs").forEach { subtitleUris.add(it.toString()) }
        extras.getString("subtitles_location")?.let { subtitleUris.add(it) }
        val subtitleNames = extras.getStringArray("subs.name")?.toList() ?: emptyList()
        val enabledSubtitle = uriArrayExtra(extras, "subs.enable").firstOrNull()?.toString()

        // Every other simple extra, so the player can show and search by what the app sent
        // (series, season, episode, year, ids). Anything that looks like a secret is left out.
        val extraFields = mutableMapOf<String, String>()
        for (key in extras.keySet()) {
            if (key == "headers" || key.startsWith("subs") || key == "subtitles_location") continue
            if (SECRET_HINTS.any { key.lowercase().contains(it) }) continue
            val value = extras.get(key)
            if (value is String || value is Number || value is Boolean) {
                extraFields[key] = value.toString()
            }
        }

        return mapOf(
            "extras" to extraFields,
            "uri" to uri.toString(),
            "mimeType" to intent.type,
            "title" to title,
            "positionMs" to position,
            "headers" to headers,
            "subtitles" to subtitleUris,
            "subtitleNames" to subtitleNames,
            "enabledSubtitle" to enabledSubtitle,
            "returnResult" to extras.getBoolean("return_result", true),
            "caller" to callingPackage,
        )
    }

    /** Device model and the video decoders it lists, for the diagnostics log. */
    private fun deviceInfo(): Map<String, Any?> {
        val codecs = mutableListOf<String>()
        for (c in android.media.MediaCodecList(android.media.MediaCodecList.ALL_CODECS).codecInfos) {
            if (c.isEncoder) continue
            val types = c.supportedTypes.filter { it.startsWith("video/") }
            if (types.isEmpty()) continue
            val kind = if (Build.VERSION.SDK_INT >= 29) {
                when {
                    c.isHardwareAccelerated -> "hw"
                    c.isSoftwareOnly -> "sw"
                    else -> "?"
                }
            } else {
                "?"
            }
            codecs.add("${c.name} $kind ${types.joinToString(",")}")
        }
        val memory = android.app.ActivityManager.MemoryInfo()
        (getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager).getMemoryInfo(memory)
        return mapOf(
            "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "android" to Build.VERSION.RELEASE,
            "codecs" to codecs,
            "ramMb" to (memory.totalMem / (1024 * 1024)).toInt(),
            "language" to java.util.Locale.getDefault().language,
            "abis" to Build.SUPPORTED_ABIS.joinToString(","),
        )
    }

    private fun numberExtra(extras: Bundle, key: String): Long {
        @Suppress("DEPRECATION")
        return when (val v = extras.get(key)) {
            is Number -> v.toLong()
            is String -> v.toLongOrNull() ?: 0L
            else -> 0L
        }
    }

    private fun uriArrayExtra(extras: Bundle, key: String): List<Uri> {
        val raw: Array<out Parcelable>? = if (Build.VERSION.SDK_INT >= 33) {
            extras.getParcelableArray(key, Parcelable::class.java)
        } else {
            @Suppress("DEPRECATION")
            extras.getParcelableArray(key)
        }
        return raw?.filterIsInstance<Uri>() ?: emptyList()
    }

    companion object {
        private const val CHANNEL = "kibaplayer/launch"
        private const val RESULT_ACTION = "com.mxtech.intent.result.VIEW"
        private val SECRET_HINTS = listOf("pass", "token", "auth", "cookie", "secret", "key")
    }
}
