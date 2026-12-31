package com.tinyasr

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.io.File
import java.io.FileNotFoundException
import java.nio.ByteBuffer

/** Decodes audio and runs TinyASR. Not thread-safe: use it from one thread only. */
internal class TinyasrEngine(private val context: Context) {
  private var models = 0L
  private var loadedModel: File? = null

  /** Returns a JSON array of words. */
  fun transcribe(source: String, model: File, vad: File, language: String): String {
    load(model, vad)
    val words = StringBuilder("[")
    decode(source) { format ->
      nativeStart(
        models,
        language,
        format.getInteger(MediaFormat.KEY_SAMPLE_RATE),
        format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
      ).let { handle ->
        object : PcmSink {
          override fun push(buffer: ByteBuffer, offset: Int, size: Int, isFloat: Boolean) {
            nativePush(handle, buffer, offset, size, isFloat)
            drain(handle, words)
          }

          override fun finish() {
            nativeFinish(handle)
            drain(handle, words)
          }

          override fun close() = nativeEnd(handle)
        }
      }
    }
    return words.append(']').toString()
  }

  fun unload() {
    if (models != 0L) nativeFree(models)
    models = 0L
    loadedModel = null
  }

  private fun load(model: File, vad: File) {
    if (models != 0L && loadedModel == model) return
    unload()
    models = nativeLoad(model.path, vad.path)
    loadedModel = model
  }

  /** Appends the words of every ready piece, joining the pieces' JSON arrays into one. */
  private fun drain(handle: Long, words: StringBuilder) {
    while (true) {
      val piece = nativeNext(handle)?.toString(Charsets.UTF_8)?.trim() ?: return
      val items = piece.removeSurrounding("[", "]")
      if (items.isBlank()) continue
      if (words.length > 1) words.append(',')
      words.append(items)
    }
  }

  private interface PcmSink {
    fun push(buffer: ByteBuffer, offset: Int, size: Int, isFloat: Boolean)
    fun finish()
    fun close()
  }

  private fun decode(source: String, open: (MediaFormat) -> PcmSink) {
    val extractor = MediaExtractor()
    var codec: MediaCodec? = null
    var sink: PcmSink? = null
    try {
      val uri = Uri.parse(source)
      val path = if (uri.scheme == null) source else uri.path.takeIf { uri.scheme == "file" }
      if (path != null) {
        if (!File(path).canRead()) throw FileNotFoundException("Can't read the audio file: $path")
        extractor.setDataSource(path)
      } else {
        extractor.setDataSource(context, uri, null)
      }

      val track = (0 until extractor.trackCount).firstOrNull {
        extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
      } ?: throw IllegalArgumentException("No audio track found in $source")
      extractor.selectTrack(track)
      val input = extractor.getTrackFormat(track)
      codec = MediaCodec.createDecoderByType(input.getString(MediaFormat.KEY_MIME)!!)
      codec.configure(input, null, null, 0)
      codec.start()

      val info = MediaCodec.BufferInfo()
      var isFloat = false
      var inputDone = false
      while (true) {
        if (!inputDone) {
          val index = codec.dequeueInputBuffer(TIMEOUT_US)
          if (index >= 0) {
            val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
            if (size < 0) {
              codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
              inputDone = true
            } else {
              codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
              extractor.advance()
            }
          }
        }
        val index = codec.dequeueOutputBuffer(info, TIMEOUT_US)
        if (index < 0) continue
        if (info.size > 0) {
          if (sink == null) {
            val output = codec.getOutputFormat(index)
            isFloat = isFloat(output)
            sink = open(output)
          }
          sink.push(codec.getOutputBuffer(index)!!, info.offset, info.size, isFloat)
        }
        codec.releaseOutputBuffer(index, false)
        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
      }
      sink?.finish()
    } finally {
      sink?.close()
      codec?.release()
      extractor.release()
    }
  }

  private fun isFloat(format: MediaFormat): Boolean {
    if (!format.containsKey(MediaFormat.KEY_PCM_ENCODING)) return false
    return when (val encoding = format.getInteger(MediaFormat.KEY_PCM_ENCODING)) {
      AudioFormat.ENCODING_PCM_16BIT -> false
      AudioFormat.ENCODING_PCM_FLOAT -> true
      else -> throw IllegalArgumentException("Unsupported PCM encoding: $encoding")
    }
  }

  private external fun nativeLoad(modelPath: String, vadPath: String): Long
  private external fun nativeFree(models: Long)
  private external fun nativeStart(models: Long, language: String, sampleRate: Int, channels: Int): Long
  private external fun nativePush(handle: Long, pcm: ByteBuffer, offset: Int, size: Int, isFloat: Boolean)
  private external fun nativeFinish(handle: Long)
  private external fun nativeNext(handle: Long): ByteArray?
  private external fun nativeEnd(handle: Long)

  companion object {
    private const val TIMEOUT_US = 10_000L

    init {
      System.loadLibrary("tinyasr_jni")
    }
  }
}
