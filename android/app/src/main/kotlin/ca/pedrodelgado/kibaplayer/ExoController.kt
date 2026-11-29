package ca.pedrodelgado.kibaplayer

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

/**
 * The ExoPlayer (Media3) engine. Decodes with Android's MediaCodec hardware decoders and
 * draws into a Flutter texture, so the Flutter controls, title bar and subtitles sit on top
 * exactly as they do with mpv. Subtitle text is sent to Flutter as plain cues and drawn there
 * with the user's subtitle style.
 *
 * One player at a time. Dart talks to it on "kibaplayer/exo" and listens on
 * "kibaplayer/exo/events" (state every 500 ms, plus tracks, cues, errors and log lines).
 */
@OptIn(UnstableApi::class)
class ExoController(
    private val context: Context,
    messenger: BinaryMessenger,
    private val textures: TextureRegistry,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val methods = MethodChannel(messenger, "kibaplayer/exo").also { it.setMethodCallHandler(this) }
    private val events = EventChannel(messenger, "kibaplayer/exo/events").also { it.setStreamHandler(this) }
    private var sink: EventChannel.EventSink? = null
    private val main = Handler(Looper.getMainLooper())

    private var player: ExoPlayer? = null
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var currentUri: Uri? = null
    private var headers: Map<String, String> = emptyMap()
    private val sideSubtitles = mutableListOf<MediaItem.SubtitleConfiguration>()
    private var droppedFrames = 0L
    private var videoDecoder = ""
    private var audioDecoder = ""
    private var completedSent = false

    private val ticker = object : Runnable {
        override fun run() {
            sendState()
            main.postDelayed(this, 500)
        }
    }

    // ---- Channels ----

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    private fun emit(type: String, data: Map<String, Any?> = emptyMap()) {
        val s = sink ?: return
        main.post { s.success(data + ("type" to type)) }
    }

    private fun log(level: String, text: String) = emit("log", mapOf("level" to level, "text" to text))

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "create" -> result.success(create(call))
                "open" -> {
                    open(call)
                    result.success(null)
                }
                "play" -> { player?.play(); result.success(null) }
                "pause" -> { player?.pause(); result.success(null) }
                "seek" -> {
                    player?.seekTo((call.argument<Number>("ms") ?: 0).toLong())
                    result.success(null)
                }
                "setRate" -> {
                    player?.setPlaybackSpeed((call.argument<Number>("rate") ?: 1.0).toFloat())
                    result.success(null)
                }
                "selectTrack" -> {
                    selectTrack(call.argument<String>("kind") ?: "", call.argument<String>("id") ?: "")
                    result.success(null)
                }
                "addSubtitle" -> {
                    addSubtitle(call.argument<String>("path") ?: "", call.argument<String>("language"), call.argument<String>("label"))
                    result.success(null)
                }
                "info" -> result.success(info())
                "dispose" -> {
                    release()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            log("error", "exo ${call.method}: ${e.message}")
            result.error("exo", e.message, null)
        }
    }

    // ---- Player ----

    private fun create(call: MethodCall): Long {
        release()
        val bufferSecs = (call.argument<Number>("bufferSeconds") ?: 30).toInt()
        val bufferBytes = (call.argument<Number>("bufferBytes") ?: (64 * 1024 * 1024)).toInt()
        val textLanguages = call.argument<List<String>>("textLanguages") ?: emptyList()
        val textOff = call.argument<Boolean>("textOff") ?: false

        val load = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                minOf(15_000, bufferSecs * 1000),
                maxOf(15_000, bufferSecs * 1000),
                2_500,
                5_000,
            )
            .setTargetBufferBytes(bufferBytes)
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()
        val renderers = DefaultRenderersFactory(context)
            .setEnableDecoderFallback(true)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)

        val p = ExoPlayer.Builder(context, renderers)
            .setLoadControl(load)
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSourceFactory()))
            .build()
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .setPreferredTextLanguages(*textLanguages.toTypedArray())
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, textOff)
            .build()
        p.addListener(listener)
        p.addAnalyticsListener(analytics)

        val tex = textures.createSurfaceProducer()
        tex.setSize(1920, 1080)
        tex.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
            override fun onSurfaceAvailable() {
                player?.setVideoSurface(tex.surface)
            }

            override fun onSurfaceCleanup() {
                player?.clearVideoSurface()
            }
        })
        p.setVideoSurface(tex.surface)
        producer = tex
        player = p
        droppedFrames = 0
        main.removeCallbacks(ticker)
        main.post(ticker)
        log("info", "exo created, buffer ${bufferSecs}s / ${bufferBytes / (1024 * 1024)} MB")
        return tex.id()
    }

    private fun dataSourceFactory(): DefaultDataSource.Factory {
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(headers["User-Agent"] ?: "KibaPlayer")
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(20_000)
            .setDefaultRequestProperties(headers.filterKeys { it != "User-Agent" })
        return DefaultDataSource.Factory(context, http)
    }

    private fun open(call: MethodCall) {
        val p = player ?: return
        val uri = Uri.parse(call.argument<String>("uri") ?: return)
        headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
        // Headers may have changed, so the data source is rebuilt for each stream.
        currentUri = uri
        sideSubtitles.clear()
        for (path in call.argument<List<String>>("subtitles") ?: emptyList()) {
            sideSubtitles.add(subtitleConfig(path, null, null))
        }
        completedSent = false
        val start = (call.argument<Number>("startMs") ?: 0).toLong()
        val source = DefaultMediaSourceFactory(dataSourceFactory()).createMediaSource(mediaItem())
        p.setMediaSource(source, start)
        p.prepare()
        p.playWhenReady = call.argument<Boolean>("play") ?: true
    }

    private fun mediaItem(): MediaItem =
        MediaItem.Builder().setUri(currentUri).setSubtitleConfigurations(sideSubtitles.toList()).build()

    private fun subtitleConfig(path: String, language: String?, label: String?): MediaItem.SubtitleConfiguration {
        val uri = if (path.startsWith("/")) Uri.fromFile(java.io.File(path)) else Uri.parse(path)
        val lower = path.lowercase()
        val mime = when {
            lower.endsWith(".vtt") -> MimeTypes.TEXT_VTT
            lower.endsWith(".ass") || lower.endsWith(".ssa") -> MimeTypes.TEXT_SSA
            lower.endsWith(".ttml") || lower.endsWith(".xml") -> MimeTypes.APPLICATION_TTML
            else -> MimeTypes.APPLICATION_SUBRIP
        }
        return MediaItem.SubtitleConfiguration.Builder(uri)
            .setMimeType(mime)
            .setLanguage(language)
            .setLabel(label)
            .setSelectionFlags(C.SELECTION_FLAG_DEFAULT)
            .build()
    }

    /** Adds a downloaded subtitle file and switches to it, keeping the playback position. */
    private fun addSubtitle(path: String, language: String?, label: String?) {
        val p = player ?: return
        if (currentUri == null || path.isEmpty()) return
        val position = p.currentPosition
        val playing = p.playWhenReady
        sideSubtitles.add(0, subtitleConfig(path, language, label))
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
            .apply { if (language != null) setPreferredTextLanguage(language) }
            .build()
        val source = DefaultMediaSourceFactory(dataSourceFactory()).createMediaSource(mediaItem())
        p.setMediaSource(source, position)
        p.prepare()
        p.playWhenReady = playing
        log("info", "exo added subtitle ${language ?: ""}")
    }

    /** id is "group:track" from the tracks event, or "no" to turn the kind off. */
    private fun selectTrack(kind: String, id: String) {
        val p = player ?: return
        val type = when (kind) {
            "video" -> C.TRACK_TYPE_VIDEO
            "audio" -> C.TRACK_TYPE_AUDIO
            else -> C.TRACK_TYPE_TEXT
        }
        val params = p.trackSelectionParameters.buildUpon()
        if (id == "no") {
            params.setTrackTypeDisabled(type, true)
        } else if (id == "auto") {
            params.setTrackTypeDisabled(type, false).clearOverridesOfType(type)
        } else {
            val parts = id.split(":")
            val group = p.currentTracks.groups.getOrNull(parts.getOrNull(0)?.toIntOrNull() ?: -1) ?: return
            val track = parts.getOrNull(1)?.toIntOrNull() ?: return
            params.setTrackTypeDisabled(type, false)
                .setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, listOf(track)))
        }
        p.trackSelectionParameters = params.build()
    }

    private fun release() {
        main.removeCallbacks(ticker)
        player?.removeListener(listener)
        player?.removeAnalyticsListener(analytics)
        player?.release()
        player = null
        producer?.release()
        producer = null
        currentUri = null
    }

    fun dispose() {
        release()
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
    }

    // ---- Events ----

    private fun sendState() {
        val p = player ?: return
        val duration = p.duration.let { if (it == C.TIME_UNSET || it < 0) 0L else it }
        emit(
            "state",
            mapOf(
                "position" to p.currentPosition,
                "duration" to (if (p.isCurrentMediaItemLive) 0L else duration),
                "buffered" to p.bufferedPosition,
                "playing" to p.isPlaying,
                "playWhenReady" to p.playWhenReady,
                "buffering" to (p.playbackState == Player.STATE_BUFFERING),
                "rate" to p.playbackParameters.speed.toDouble(),
                "width" to p.videoSize.width,
                "height" to p.videoSize.height,
                "pixelRatio" to p.videoSize.pixelWidthHeightRatio.toDouble(),
            ),
        )
    }

    private fun tracksEvent(tracks: Tracks) {
        val list = mutableListOf<Map<String, Any?>>()
        tracks.groups.forEachIndexed { g, group ->
            val kind = when (group.type) {
                C.TRACK_TYPE_VIDEO -> "video"
                C.TRACK_TYPE_AUDIO -> "audio"
                C.TRACK_TYPE_TEXT -> "text"
                else -> return@forEachIndexed
            }
            for (t in 0 until group.length) {
                val f = group.getTrackFormat(t)
                list.add(
                    mapOf(
                        "kind" to kind,
                        "id" to "$g:$t",
                        "selected" to group.isTrackSelected(t),
                        "supported" to group.isTrackSupported(t),
                        "language" to f.language,
                        "label" to f.label,
                        "codec" to (f.codecs ?: f.sampleMimeType),
                        "width" to f.width,
                        "height" to f.height,
                        "fps" to f.frameRate.toDouble(),
                        "channels" to f.channelCount,
                        "sampleRate" to f.sampleRate,
                        "bitrate" to f.bitrate,
                    ),
                )
            }
        }
        emit("tracks", mapOf("tracks" to list))
    }

    private val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
            if (state == Player.STATE_ENDED && !completedSent) {
                completedSent = true
                emit("completed")
            }
            sendState()
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) = sendState()

        override fun onPlaybackParametersChanged(playbackParameters: PlaybackParameters) = sendState()

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width > 0 && videoSize.height > 0) producer?.setSize(videoSize.width, videoSize.height)
            sendState()
        }

        override fun onTracksChanged(tracks: Tracks) = tracksEvent(tracks)

        override fun onCues(cueGroup: CueGroup) {
            val text = cueGroup.cues.mapNotNull { it.text?.toString() }.joinToString("\n")
            emit("cues", mapOf("text" to text))
        }

        override fun onPlayerError(error: PlaybackException) {
            emit("error", mapOf("message" to "${error.errorCodeName}: ${error.message ?: ""}"))
        }
    }

    private val analytics = object : AnalyticsListener {
        override fun onVideoDecoderInitialized(
            eventTime: AnalyticsListener.EventTime,
            decoderName: String,
            initializedTimestampMs: Long,
            initializationDurationMs: Long,
        ) {
            videoDecoder = decoderName
            log("info", "exo video decoder $decoderName")
        }

        override fun onAudioDecoderInitialized(
            eventTime: AnalyticsListener.EventTime,
            decoderName: String,
            initializedTimestampMs: Long,
            initializationDurationMs: Long,
        ) {
            audioDecoder = decoderName
            log("info", "exo audio decoder $decoderName")
        }

        override fun onVideoInputFormatChanged(
            eventTime: AnalyticsListener.EventTime,
            format: Format,
            decoderReuseEvaluation: DecoderReuseEvaluation?,
        ) {
            log("info", "exo video ${format.sampleMimeType} ${format.codecs ?: ""} ${format.width}x${format.height} ${format.frameRate}fps")
        }

        override fun onAudioInputFormatChanged(
            eventTime: AnalyticsListener.EventTime,
            format: Format,
            decoderReuseEvaluation: DecoderReuseEvaluation?,
        ) {
            log("info", "exo audio ${format.sampleMimeType} ${format.channelCount}ch ${format.sampleRate}Hz")
        }

        override fun onDroppedVideoFrames(eventTime: AnalyticsListener.EventTime, droppedFrames: Int, elapsedMs: Long) {
            this@ExoController.droppedFrames += droppedFrames
        }
    }

    // ---- Info panel ----

    private fun info(): Map<String, Any?> {
        val p = player ?: return emptyMap()
        val v = p.videoFormat
        val a = p.audioFormat
        val transfer = v?.colorInfo?.colorTransfer
        val range = when (transfer) {
            C.COLOR_TRANSFER_ST2084 -> "HDR10 (PQ)"
            C.COLOR_TRANSFER_HLG -> "HLG"
            null -> ""
            else -> "SDR"
        }
        val passthrough = a?.sampleMimeType?.let {
            it == MimeTypes.AUDIO_AC3 || it == MimeTypes.AUDIO_E_AC3 || it == MimeTypes.AUDIO_E_AC3_JOC ||
                it == MimeTypes.AUDIO_DTS || it == MimeTypes.AUDIO_DTS_HD || it == MimeTypes.AUDIO_TRUEHD
        } == true && audioDecoder.isEmpty()
        val ext = currentUri?.lastPathSegment?.substringAfterLast('.', "")?.lowercase() ?: ""
        return mapOf(
            "videoCodec" to (v?.codecs ?: v?.sampleMimeType ?: ""),
            "resolution" to (if (v != null) "${v.width}x${v.height}" else "x"),
            "fps" to (v?.frameRate?.takeIf { it > 0 }?.toString() ?: ""),
            "decoder" to videoDecoder,
            "range" to range,
            "container" to ext,
            "videoBitrate" to (v?.bitrate?.takeIf { it > 0 }?.toString() ?: ""),
            "audioCodec" to (a?.codecs ?: a?.sampleMimeType ?: ""),
            "audioChannels" to (a?.channelCount?.takeIf { it > 0 }?.let { "${it}ch" } ?: ""),
            "audioDecoder" to audioDecoder,
            "passthrough" to passthrough,
            "sampleRate" to (a?.sampleRate?.takeIf { it > 0 }?.toString() ?: ""),
            "bufferSeconds" to ((p.bufferedPosition - p.currentPosition).coerceAtLeast(0) / 1000.0).toString(),
            "droppedFrames" to droppedFrames.toString(),
        )
    }
}
