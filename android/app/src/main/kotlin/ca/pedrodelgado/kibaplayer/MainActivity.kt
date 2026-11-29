package ca.pedrodelgado.kibaplayer

import android.Manifest
import android.app.AlertDialog
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.storage.StorageManager
import android.os.Parcelable
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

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
    private var mediaScope: CoroutineScope? = null
    private var filePickerResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        billing = BillingManager(this, flutterEngine.dartExecutor.binaryMessenger)
        exo = ExoController(applicationContext, flutterEngine.dartExecutor.binaryMessenger, flutterEngine.renderer)
        mediaScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getLaunchRequest" -> result.success(launchRequest(intent))
                    "deviceInfo" -> result.success(deviceInfo())
                    "pickMedia" -> pickMedia(result)
                    "readVideoHashRanges" -> {
                        val uri = call.argument<String>("uri")?.let(Uri::parse)
                        val scope = mediaScope
                        if (scope == null || uri?.scheme != "content") {
                            result.success(null)
                        } else {
                            scope.launch {
                                val ranges = withContext(Dispatchers.IO) {
                                    runCatching { readVideoHashRanges(uri) }.getOrNull()
                                }
                                result.success(ranges)
                            }
                        }
                    }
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
        filePickerResult?.success(null)
        filePickerResult = null
        mediaScope?.cancel()
        mediaScope = null
        channel?.setMethodCallHandler(null)
        channel = null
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

    @Suppress("DEPRECATION")
    private fun pickMedia(result: MethodChannel.Result) {
        if (filePickerResult != null) {
            result.success(null)
            return
        }
        val picker = sequenceOf(Intent.ACTION_OPEN_DOCUMENT, Intent.ACTION_GET_CONTENT).mapNotNull { action ->
            val request = Intent(action).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("video/*", "audio/*"))
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val target = packageManager.queryIntentActivities(request, PackageManager.MATCH_DEFAULT_ONLY)
                .firstOrNull { it.activityInfo.packageName != "com.android.tv.frameworkpackagestubs" }
                ?.activityInfo ?: return@mapNotNull null
            request.setComponent(ComponentName(target.packageName, target.name))
        }.firstOrNull()
        filePickerResult = result
        if (picker == null) {
            openBuiltInPicker()
            return
        }
        try {
            startActivityForResult(picker, PICK_MEDIA)
        } catch (_: ActivityNotFoundException) {
            openBuiltInPicker()
        }
    }

    private fun mediaPermissions() = if (Build.VERSION.SDK_INT >= 33) {
        arrayOf(Manifest.permission.READ_MEDIA_VIDEO, Manifest.permission.READ_MEDIA_AUDIO)
    } else {
        arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
    }

    private fun openBuiltInPicker() {
        val permissions = mediaPermissions()
        if (permissions.any { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) {
            showLocalFiles()
        } else {
            requestPermissions(permissions, READ_LOCAL_MEDIA)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != READ_LOCAL_MEDIA || filePickerResult == null) return
        if (grantResults.any { it == PackageManager.PERMISSION_GRANTED }) {
            showLocalFiles()
        } else {
            filePickerResult?.error("storage_permission_denied", "Media access was denied.", null)
            filePickerResult = null
        }
    }

    private fun finishLocalPicker(file: File? = null) {
        val result = filePickerResult ?: return
        filePickerResult = null
        val scope = mediaScope
        if (file == null || scope == null) {
            result.success(null)
            return
        }
        scope.launch {
            val selection = withContext(Dispatchers.IO) {
                localMediaSelection(Uri.fromFile(file), file.name, file)
            }
            result.success(selection)
        }
    }

    @Suppress("DEPRECATION")
    private fun showLocalFiles() {
        val roots = mutableListOf("Internal storage" to Environment.getExternalStorageDirectory())
        if (Build.VERSION.SDK_INT >= 30) {
            getSystemService(StorageManager::class.java)?.storageVolumes.orEmpty().forEach { volume ->
                if (volume.isRemovable) {
                    volume.directory?.let { roots.add(volume.getDescription(this) to it) }
                }
            }
        }
        AlertDialog.Builder(this)
            .setTitle("Load local media file")
            .setItems(roots.map { it.first }.toTypedArray()) { _, index ->
                browseLocalFolder(roots[index].second, roots[index].second)
            }
            .setNegativeButton("Cancel") { _, _ -> finishLocalPicker() }
            .setOnCancelListener { finishLocalPicker() }
            .show()
    }

    private fun browseLocalFolder(folder: File, root: File) {
        val scope = mediaScope ?: return finishLocalPicker()
        scope.launch {
            val entries = withContext(Dispatchers.IO) {
                runCatching {
                    folder.listFiles()?.filter { file ->
                        !file.name.startsWith(".") && (file.isDirectory || isMediaFile(file))
                    }?.sortedWith(compareBy<File> { !it.isDirectory }.thenBy { it.name.lowercase() })
                }.getOrNull()
            }
            if (filePickerResult == null) return@launch
            val dialog = AlertDialog.Builder(this@MainActivity)
                .setTitle(if (folder == root) "Choose a media file" else folder.name)
                .setNegativeButton("Back") { _, _ ->
                    if (folder == root) showLocalFiles() else browseLocalFolder(folder.parentFile ?: root, root)
                }
                .setOnCancelListener { finishLocalPicker() }
            if (entries.isNullOrEmpty()) {
                dialog.setMessage(if (entries == null) "This folder is unavailable." else "No audio or video files in this folder.")
            } else {
                dialog.setItems(entries.map { if (it.isDirectory) "${it.name}/" else it.name }.toTypedArray()) { _, index ->
                    val file = entries[index]
                    if (file.isDirectory) browseLocalFolder(file, root) else finishLocalPicker(file)
                }
            }
            dialog.show()
        }
    }

    private fun isMediaFile(file: File): Boolean {
        val extension = file.extension.lowercase()
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
        return mime?.startsWith("video/") == true || mime?.startsWith("audio/") == true ||
            extension in MEDIA_EXTENSIONS
    }

    @Deprecated("Uses FlutterActivity's activity-result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK_MEDIA) return
        val result = filePickerResult ?: return
        filePickerResult = null
        val uri = data?.data
        val scope = mediaScope
        if (resultCode != Activity.RESULT_OK || uri?.scheme != "content" || scope == null) {
            result.success(null)
            return
        }
        scope.launch {
            val selection = withContext(Dispatchers.IO) {
                val name = runCatching {
                    contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                        if (it.moveToFirst()) it.getString(0) else null
                    }
                }.getOrNull()
                localMediaSelection(uri, name, sharedStorageFile(uri))
            }
            result.success(selection)
        }
    }

    private fun localMediaSelection(uri: Uri, name: String?, file: File?): Map<String, String?> {
        val subtitle = runCatching {
            if (file == null || file.extension.isEmpty()) return@runCatching null
            val filename = "${file.nameWithoutExtension}.srt"
            val folder = file.parentFile ?: return@runCatching null
            File(folder, filename).takeIf { it.isFile && it.canRead() }
                ?: folder.listFiles()?.firstOrNull {
                    it.name.equals(filename, ignoreCase = true) && it.isFile && it.canRead()
                }
        }.getOrNull()
        return mapOf(
            "uri" to uri.toString(),
            "fileName" to name,
            "subtitleUri" to subtitle?.let { Uri.fromFile(it).toString() },
            "subtitleName" to subtitle?.name,
        )
    }

    @Suppress("DEPRECATION")
    private fun sharedStorageFile(uri: Uri): File? {
        if (uri.authority != "com.android.externalstorage.documents") return null
        return runCatching {
            val parts = DocumentsContract.getDocumentId(uri).split(':', limit = 2)
            if (parts.size != 2) return@runCatching null
            val root = if (parts[0] == "primary") {
                Environment.getExternalStorageDirectory()
            } else if (Build.VERSION.SDK_INT >= 30) {
                getSystemService(StorageManager::class.java)?.storageVolumes
                    ?.firstOrNull { it.uuid.equals(parts[0], ignoreCase = true) }?.directory
            } else {
                null
            } ?: return@runCatching null
            File(root, parts[1]).canonicalFile.takeIf {
                it.path.startsWith(root.canonicalPath + File.separator)
            }
        }.getOrNull()
    }

    private fun readVideoHashRanges(uri: Uri): Map<String, Any>? {
        val descriptor = contentResolver.openFileDescriptor(uri, "r") ?: return null
        return ParcelFileDescriptor.AutoCloseInputStream(descriptor).use { input ->
            val file = input.channel
            val size = file.size()
            if (size < 2L * HASH_CHUNK_BYTES) return null
            val first = readHashRange(file, 0) ?: return null
            val last = readHashRange(file, size - HASH_CHUNK_BYTES) ?: return null
            mapOf("size" to size, "first" to first, "last" to last)
        }
    }

    private fun readHashRange(file: FileChannel, start: Long): ByteArray? {
        val bytes = ByteBuffer.allocate(HASH_CHUNK_BYTES)
        while (bytes.hasRemaining()) {
            if (file.read(bytes, start + bytes.position()) <= 0) return null
        }
        return bytes.array()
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
        private const val PICK_MEDIA = 26410
        private const val READ_LOCAL_MEDIA = 26411
        private val MEDIA_EXTENSIONS = setOf("mkv", "mp4", "m4v", "avi", "mov", "webm", "ts", "m2ts", "flac", "opus", "m4a", "wav")
        private const val HASH_CHUNK_BYTES = 64 * 1024
        private const val RESULT_ACTION = "com.mxtech.intent.result.VIEW"
        private val SECRET_HINTS = listOf("pass", "token", "auth", "cookie", "secret", "key")
    }
}
