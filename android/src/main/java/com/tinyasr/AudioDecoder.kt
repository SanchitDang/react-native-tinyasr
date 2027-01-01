package com.tinyasr

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.io.File
import java.io.FileNotFoundException

/** Decodes any audio Android supports into the mono 16 kHz float samples TinyASR needs. */
internal class AudioDecoder(private val context: Context) {

  /**
   * Calls [onAudio] with about a second of audio at a time. Before that, calls [onDuration] with the length in
   * seconds if the file says how long it is.
   */
  fun decode(source: String, onDuration: (Double) -> Unit, onAudio: (FloatArray) -> Unit) {
    val extractor = MediaExtractor()
    var codec: MediaCodec? = null
    var converter = 0L
    try {
      open(extractor, source)
      val track = (0 until extractor.trackCount).firstOrNull {
        extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
      } ?: throw IllegalArgumentException("No audio track found in $source")
      extractor.selectTrack(track)
      val input = extractor.getTrackFormat(track)
      if (input.containsKey(MediaFormat.KEY_DURATION)) onDuration(input.getLong(MediaFormat.KEY_DURATION) / 1e6)
      codec = MediaCodec.createDecoderByType(input.getString(MediaFormat.KEY_MIME)!!)
      codec.configure(input, null, null, 0)
      codec.start()

      val info = MediaCodec.BufferInfo()
      var isFloat = false
      var inputDone = false
      while (true) {
        while (!inputDone) {
          val index = codec.dequeueInputBuffer(0)
          if (index < 0) break
          val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
          if (size < 0) {
            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            inputDone = true
          } else {
            codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
            extractor.advance()
          }
        }
        val index = codec.dequeueOutputBuffer(info, TIMEOUT_US)
        if (index < 0) continue
        if (info.size > 0) {
          if (converter == 0L) {
            val output = codec.getOutputFormat(index)
            isFloat = isFloat(output)
            converter = TinyasrNative.newConverter(
              output.getInteger(MediaFormat.KEY_SAMPLE_RATE),
              output.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            )
          }
          TinyasrNative.convert(converter, codec.getOutputBuffer(index)!!, info.offset, info.size, isFloat)
            ?.let(onAudio)
        }
        codec.releaseOutputBuffer(index, false)
        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
      }
      if (converter != 0L) onAudio(TinyasrNative.finishConverter(converter))
    } finally {
      if (converter != 0L) TinyasrNative.freeConverter(converter)
      codec?.release()
      extractor.release()
    }
  }

  private fun open(extractor: MediaExtractor, source: String) {
    val uri = Uri.parse(source)
    val path = if (uri.scheme == null) source else uri.path.takeIf { uri.scheme == "file" }
    if (path == null) {
      extractor.setDataSource(context, uri, null)
      return
    }
    if (!File(path).canRead()) throw FileNotFoundException("Can't read the audio file: $path")
    extractor.setDataSource(path)
  }

  private fun isFloat(format: MediaFormat): Boolean {
    if (!format.containsKey(MediaFormat.KEY_PCM_ENCODING)) return false
    return when (val encoding = format.getInteger(MediaFormat.KEY_PCM_ENCODING)) {
      AudioFormat.ENCODING_PCM_16BIT -> false
      AudioFormat.ENCODING_PCM_FLOAT -> true
      else -> throw IllegalArgumentException("Unsupported PCM encoding: $encoding")
    }
  }

  private companion object {
    const val TIMEOUT_US = 10_000L
  }
}
