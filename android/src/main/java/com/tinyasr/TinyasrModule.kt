package com.tinyasr

import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class TinyasrModule(reactContext: ReactApplicationContext) :
  NativeTinyasrSpec(reactContext) {

  private val store = ModelStore(reactContext)

  // TinyASR objects are not thread-safe, so everything that touches the engine runs on this one thread.
  private val engineThread = Executors.newSingleThreadExecutor()
  private val downloadThread = Executors.newSingleThreadExecutor()
  private var engine: TinyasrEngine? = null

  override fun isDownloaded(name: String, sha256: String, promise: Promise) =
    downloadThread.run("E_STORAGE", promise) { store.file(name, sha256).exists() }

  override fun download(name: String, url: String, sha256: String, promise: Promise) =
    downloadThread.run("E_DOWNLOAD", promise) {
      store.download(name, url, sha256) { received, total ->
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
    source: String,
    language: String,
    modelName: String,
    modelSha256: String,
    vadName: String,
    vadSha256: String,
    promise: Promise
  ) = engineThread.run("E_TRANSCRIBE", promise) {
    val model = store.file(modelName, modelSha256)
    val vad = store.file(vadName, vadSha256)
    check(model.exists() && vad.exists()) {
      "The model for \"$language\" is not downloaded. Call downloadModel(\"$language\") first."
    }
    val current = engine ?: TinyasrEngine(reactApplicationContext).also { engine = it }
    current.transcribe(source, model, vad, language)
  }

  override fun unload(promise: Promise) = engineThread.run("E_UNLOAD", promise) {
    engine?.unload()
    null
  }

  override fun invalidate() {
    engineThread.execute { engine?.unload() }
    engineThread.shutdown()
    downloadThread.shutdownNow()
    super.invalidate()
  }

  private fun ExecutorService.run(code: String, promise: Promise, block: () -> Any?) {
    execute {
      try {
        promise.resolve(block())
      } catch (e: UnsatisfiedLinkError) {
        promise.reject("E_UNSUPPORTED_DEVICE", "TinyASR needs a 64-bit device (arm64-v8a or x86_64).", e)
      } catch (e: NoClassDefFoundError) { // thrown on later attempts, after the first failed load
        promise.reject("E_UNSUPPORTED_DEVICE", "TinyASR needs a 64-bit device (arm64-v8a or x86_64).", e)
      } catch (e: Exception) {
        promise.reject(code, e.message ?: e.toString(), e)
      }
    }
  }

  companion object {
    const val NAME = NativeTinyasrSpec.NAME
  }
}
