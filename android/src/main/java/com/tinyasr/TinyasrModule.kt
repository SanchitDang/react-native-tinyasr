package com.tinyasr

import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import java.util.concurrent.CancellationException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference

class TinyasrModule(reactContext: ReactApplicationContext) :
  NativeTinyasrSpec(reactContext) {

  private val store = ModelStore(reactContext)

  // TinyASR objects are not thread-safe, so everything that touches the engine runs on this one thread.
  private val engineThread = Executors.newSingleThreadExecutor()
  private val downloadThread = Executors.newSingleThreadExecutor()
  private var engine: TinyasrEngine? = null

  /** The current microphone session, from startListening until its last event was sent. */
  private val listening = AtomicReference<Listening?>(null)

  /** Ids of downloads and transcriptions that must stop. */
  private val cancelled = ConcurrentHashMap.newKeySet<Double>()
  @Volatile private var closed = false

  private class Listening {
    @Volatile var stopped = false
  }

  override fun isDownloaded(name: String, sha256: String, promise: Promise) =
    downloadThread.run("E_STORAGE", promise) { store.file(name, sha256).exists() }

  override fun download(id: Double, name: String, url: String, sha256: String, promise: Promise) =
    downloadThread.runCancellable(id, "E_DOWNLOAD", promise) {
      store.download(name, url, sha256, { isCancelled(id) }) { received, total ->
        emitOnDownloadProgress(
          Arguments.createMap().apply {
            putString("name", name)
            putDouble("received", received.toDouble())
            putDouble("total", total.toDouble())
          }
        )
      }
      null
    }

  override fun remove(name: String, sha256: String, promise: Promise) =
    downloadThread.run("E_STORAGE", promise) {
      store.file(name, sha256).delete()
      null
    }

  override fun transcribe(
    id: Double,
    source: String,
    language: String,
    terms: String,
    modelName: String,
    modelSha256: String,
    vadName: String,
    vadSha256: String,
    promise: Promise
  ) {
    if (rejectIfListening(promise)) return
    engineThread.runCancellable(id, "E_TRANSCRIBE", promise) {
      val model = downloaded(modelName, modelSha256, language)
      val vad = downloaded(vadName, vadSha256, language)
      engine().transcribe(source, model, vad, language, terms, { isCancelled(id) }) { progress ->
        emitOnTranscribeProgress(
          Arguments.createMap().apply {
            putDouble("id", id)
            putDouble("progress", progress)
          }
        )
      }
    }
  }

  override fun cancel(id: Double) {
    cancelled.add(id)
  }

  private fun isCancelled(id: Double) = closed || id in cancelled

  override fun startListening(
    language: String,
    terms: String,
    modelName: String,
    modelSha256: String,
    vadName: String,
    vadSha256: String,
    promise: Promise
  ) {
    val session = Listening()
    if (!listening.compareAndSet(null, session)) {
      rejectIfListening(promise)
      return
    }
    // Occupies the engine thread until the session ends.
    engineThread.execute {
      var started = false
      var error: Throwable? = null
      try {
        engine().listen(
          downloaded(modelName, modelSha256, language),
          downloaded(vadName, vadSha256, language),
          language,
          terms,
          isStopped = { session.stopped },
          onStarted = {
            started = true
            promise.resolve(null)
          },
          onEvents = { events ->
            emitOnSpeech(Arguments.createMap().apply { putString("events", events) })
          }
        )
      } catch (e: Exception) {
        error = e
      } catch (e: LinkageError) {
        error = e
      }
      listening.set(null)
      if (!started) {
        reject(promise, "E_LISTEN", error ?: IllegalStateException("Could not start listening"))
      } else if (error != null) {
        emitOnListeningFailed(
          Arguments.createMap().apply { putString("message", error.message ?: error.toString()) }
        )
      }
    }
  }

  override fun stopListening(promise: Promise) {
    val session = listening.get()
    if (session == null) {
      promise.resolve(null)
      return
    }
    session.stopped = true
    // Runs after the session, so every event has been sent before the promise resolves.
    engineThread.run("E_LISTEN", promise) { null }
  }

  override fun unload(promise: Promise) {
    if (rejectIfListening(promise)) return
    engineThread.run("E_UNLOAD", promise) {
      engine?.unload()
      null
    }
  }

  private fun engine() = engine ?: TinyasrEngine(reactApplicationContext).also { engine = it }

  private fun downloaded(name: String, sha256: String, language: String) = store.file(name, sha256).also {
    check(it.exists()) {
      "The model for \"$language\" is not downloaded. Call downloadModel(\"$language\") first."
    }
  }

  private fun rejectIfListening(promise: Promise): Boolean {
    if (listening.get() == null) return false
    promise.reject("E_BUSY", "Already listening. Call stopListening() first.")
    return true
  }

  override fun invalidate() {
    closed = true
    listening.get()?.stopped = true
    engineThread.execute { engine?.unload() }
    engineThread.shutdown()
    downloadThread.shutdownNow()
    super.invalidate()
  }

  private fun ExecutorService.runCancellable(id: Double, code: String, promise: Promise, block: () -> Any?) =
    run(code, promise) {
      try {
        if (isCancelled(id)) throw CancellationException("Cancelled")
        block()
      } finally {
        cancelled.remove(id)
      }
    }

  private fun ExecutorService.run(code: String, promise: Promise, block: () -> Any?) {
    execute {
      try {
        promise.resolve(block())
      } catch (e: Exception) {
        reject(promise, code, e)
      } catch (e: LinkageError) {
        reject(promise, code, e)
      }
    }
  }

  private fun reject(promise: Promise, code: String, error: Throwable) {
    if (error is LinkageError) { // the native library does not exist for this CPU
      promise.reject("E_UNSUPPORTED_DEVICE", "TinyASR needs a 64-bit device (arm64-v8a or x86_64).", error)
    } else {
      promise.reject(if (error is CancellationException) "E_CANCELLED" else code, error.message ?: error.toString(), error)
    }
  }

  companion object {
    const val NAME = NativeTinyasrSpec.NAME
  }
}
