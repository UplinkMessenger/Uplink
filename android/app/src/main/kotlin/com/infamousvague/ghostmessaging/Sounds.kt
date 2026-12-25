package com.infamousvague.ghostmessaging

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import android.media.MediaDataSource

/**
 * The app's interface sounds on the phone (lib/app/sounds.dart): a sound's WAV, already at the loudness wanted, played
 * once or over and over (ringing). Played as the sounds of an app's own screen (sonification), so the phone's
 * silent and Do Not Disturb modes and its media volume rule them; a ring plays as a ringtone does.
 */
object Sounds {
    /** The ring playing over and over, if one is: the only sound [stop] ends. */
    private var looping: MediaPlayer? = null
    /** Shared by open chats and system channels, including when Dart is asleep. */
    fun enabled(context: Context, tone: Notifier.Tone): Boolean {
        val ui = context.getSharedPreferences("ui", Context.MODE_PRIVATE)
        return ui.getString("sounds", "on") != "off" && ui.getString("sound_${tone.file}", "on") != "off" &&
            (tone == Notifier.Tone.MESSAGE || ui.getString("sound_quiet", "33") != "0")
    }

    /** The `ghost/sound` channel: play (a WAV's bytes, once or looped) and stop. A sound that fails is not heard. */
    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "ghost/sound").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "play" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes != null) play(bytes, call.argument<Boolean>("loop") == true, call.argument<Boolean>("preview") == true)
                        result.success(null)
                    }
                    "stop" -> { stop(); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.success(null)
            }
        }
    }

    /** Read from memory so rapid controls never overwrite a file still playing. */
    private class Wav(private val bytes: ByteArray) : MediaDataSource() {
        override fun getSize() = bytes.size.toLong()
        override fun close() {}
        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (position < 0 || position >= bytes.size) return -1
            val start = position.toInt()
            val n = minOf(size, bytes.size - start)
            bytes.copyInto(buffer, offset, start, start + n)
            return n
        }
    }

    private fun play(bytes: ByteArray, loop: Boolean, preview: Boolean = false, message: Boolean = false) {
        if (loop || preview) stop()
        val player = MediaPlayer()
        try {
            player.setAudioAttributes(AudioAttributes.Builder()
                .setUsage(when {
                    loop -> AudioAttributes.USAGE_NOTIFICATION_RINGTONE
                    message -> AudioAttributes.USAGE_NOTIFICATION_COMMUNICATION_INSTANT
                    else -> AudioAttributes.USAGE_ASSISTANCE_SONIFICATION
                })
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build())
            player.setDataSource(Wav(bytes))
            player.isLooping = loop
            player.setOnCompletionListener { release(it) }
            player.setOnErrorListener { p, _, _ -> release(p); true }
            player.prepare()
            player.start()
            if (loop || preview) looping = player
        } catch (_: Exception) {
            release(player)
        }
    }

    private fun release(player: MediaPlayer) {
        if (looping === player) looping = null
        player.release()
    }

    /** Ends the ring; sounds played once run to their end. */
    fun stop() {
        looping?.let { try { it.stop() } catch (_: Exception) {}; it.release() }
        looping = null
    }

    /**
     * The new message sound (lib/app/sounds.dart), played by the phone itself: a text arrived in the conversation
     * open in front, where no notification is shown (Notifier.incoming).
     */
    fun messageIn(context: Context, callsign: ByteArray? = null) {
        if (!enabled(context, Notifier.Tone.MESSAGE)) return
        try {
            // Read whole rather than by file descriptor, which needs the file stored uncompressed in the APK.
            val folder = when (context.getSharedPreferences("ui", Context.MODE_PRIVATE).getString("sound_motion", "")) {
                "center" -> "center/"
                "orbit" -> "orbit/"
                else -> ""
            }
            val bytes = callsign ?: context.assets.open("flutter_assets/assets/sounds/${folder}new-message.wav").use { it.readBytes() }
            play(bytes, loop = false, message = callsign != null)
        } catch (_: Exception) {}
    }
}
