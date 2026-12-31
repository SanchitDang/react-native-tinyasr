package com.tinyasr

import android.content.Context
import java.io.File
import java.util.concurrent.ArrayBlockingQueue
import kotlin.concurrent.thread

/** Runs TinyASR. Not thread-safe: use it from one thread only. */
internal class TinyasrEngine(context: Context) {
  private val decoder = AudioDecoder(context)
  private var models = 0L
  private var loadedModel: File? = null

  /** Returns a JSON array of words. */
  fun transcribe(source: String, model: File, vad: File, language: String, terms: String): String {
    load(model, vad)
    val file = TinyasrNative.startFile(models, language, terms.toByteArray())
    try {
      val words = StringBuilder("[")
      decodeInBackground(source) { audio ->
        TinyasrNative.pushFile(file, audio)
        drain(file, words)
      }
      TinyasrNative.finishFile(file)
      drain(file, words)
      return words.append(']').toString()
    } finally {
      TinyasrNative.freeFile(file)
    }
  }

  /**
   * Transcribes the microphone until [isStopped] returns true. [onEvents] gets JSON arrays of TinyASR events.
   * If the microphone fails, the last sentence is still delivered before the exception is thrown.
   */
  fun listen(
    model: File,
    vad: File,
    language: String,
    terms: String,
    isStopped: () -> Boolean,
    onStarted: () -> Unit,
    onEvents: (String) -> Unit
  ) {
    load(model, vad)
    val session = TinyasrNative.startSession(models, language, terms.toByteArray())
    val microphone = Microphone()
    fun push(count: Int) {
      if (count == 0) return
      val events = TinyasrNative.pushSession(session, microphone.samples, count)?.toString(Charsets.UTF_8)
      if (events != null && events != "[]") onEvents(events)
    }
    try {
      microphone.start()
      onStarted()
      try {
        while (!isStopped()) push(microphone.read())
        push(microphone.readReady())
        microphone.stop()
      } finally {
        TinyasrNative.finishSession(session)?.let { onEvents(it.toString(Charsets.UTF_8)) }
      }
    } finally {
      microphone.release()
      TinyasrNative.freeSession(session)
    }
  }

  fun unload() {
    if (models != 0L) TinyasrNative.freeModels(models)
    models = 0L
    loadedModel = null
  }

  private fun load(model: File, vad: File) {
    if (models != 0L && loadedModel == model) return
    unload()
    models = TinyasrNative.loadModels(model.path, vad.path)
    loadedModel = model
  }

  /**
   * Decodes on another thread while [onAudio] runs on this one, because waiting for the decoder is slow.
   * The queue is bounded, so a long recording is never held in memory whole.
   */
  private fun decodeInBackground(source: String, onAudio: (FloatArray) -> Unit) {
    val queue = ArrayBlockingQueue<Result<FloatArray?>>(QUEUED_SECONDS)
    val worker = thread(name = "tinyasr-decoder") {
      try {
        val result = runCatching<FloatArray?> {
          TinyasrNative.useAllCores()
          decoder.decode(source) { queue.put(Result.success(it)) }
          null
        }
        queue.put(result)
      } catch (_: InterruptedException) {
        // The transcription failed and nobody reads the queue any more.
      }
    }
    try {
      while (true) onAudio(queue.take().getOrThrow() ?: return)
    } finally {
      worker.interrupt()
      worker.join()
    }
  }

  /** Appends the words of every ready piece, joining the pieces' JSON arrays into one. */
  private fun drain(file: Long, words: StringBuilder) {
    while (true) {
      val piece = TinyasrNative.nextWords(file)?.toString(Charsets.UTF_8)?.trim() ?: return
      val items = piece.removeSurrounding("[", "]")
      if (items.isBlank()) continue
      if (words.length > 1) words.append(',')
      words.append(items)
    }
  }

  private companion object {
    const val QUEUED_SECONDS = 8
  }
}
