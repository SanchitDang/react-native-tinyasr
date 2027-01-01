package com.tinyasr

import android.content.Context
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.CancellationException
import java.util.zip.GZIPInputStream

/** Downloads, verifies and stores model files in app-private storage that is not backed up. */
internal class ModelStore(context: Context) {
  private val directory = File(context.noBackupFilesDir, "tinyasr")

  /** The checksum is part of the name, so a new model version never reuses an old file. */
  fun file(name: String, sha256: String) = File(directory, "$name-${sha256.take(12)}")

  /** Throws a CancellationException soon after [isCancelled] starts to return true. */
  fun download(
    name: String,
    url: String,
    sha256: String,
    isCancelled: () -> Boolean,
    onProgress: (Long, Long) -> Unit
  ) {
    val target = file(name, sha256)
    if (target.exists()) return
    directory.mkdirs()
    val archive = File(directory, "${target.name}.gz.part")
    val unpacked = File(directory, "${target.name}.part")
    try {
      val actual = fetch(url, archive, isCancelled, onProgress)
      if (actual != sha256) throw IOException("Checksum mismatch for $name: expected $sha256, got $actual")
      GZIPInputStream(archive.inputStream().buffered()).use { input ->
        unpacked.outputStream().use { input.copyTo(it) }
      }
      if (!unpacked.renameTo(target)) throw IOException("Could not save $name")
    } finally {
      archive.delete()
      unpacked.delete()
    }
  }

  private fun fetch(
    url: String,
    target: File,
    isCancelled: () -> Boolean,
    onProgress: (Long, Long) -> Unit
  ): String {
    val connection = URL(url).openConnection() as HttpURLConnection
    connection.connectTimeout = 15_000
    connection.readTimeout = 30_000
    // Without this, Android may unpack the gzip itself and the checksum would not match.
    connection.setRequestProperty("Accept-Encoding", "identity")
    try {
      if (connection.responseCode != HttpURLConnection.HTTP_OK) {
        throw IOException("Download failed with HTTP ${connection.responseCode}: $url")
      }
      val total = connection.contentLengthLong
      val digest = MessageDigest.getInstance("SHA-256")
      val buffer = ByteArray(64 * 1024)
      var received = 0L
      var reported = 0L
      connection.inputStream.use { input ->
        target.outputStream().use { output ->
          while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            if (isCancelled()) throw CancellationException("Cancelled")
            output.write(buffer, 0, count)
            digest.update(buffer, 0, count)
            received += count
            if (received - reported >= PROGRESS_STEP || received == total) {
              reported = received
              onProgress(received, total)
            }
          }
        }
      }
      return digest.digest().joinToString("") { "%02x".format(it) }
    } finally {
      connection.disconnect()
    }
  }

  private companion object {
    const val PROGRESS_STEP = 256 * 1024
  }
}
