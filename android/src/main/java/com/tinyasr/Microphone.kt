package com.tinyasr

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import java.io.IOException

/** Records mono 16 kHz float samples. The app must hold the RECORD_AUDIO permission. */
@SuppressLint("MissingPermission")
internal class Microphone {
  // Transcribing a sentence can take seconds on a slow phone. Meanwhile Android keeps recording into this buffer.
  private val record = AudioRecord(
    MediaRecorder.AudioSource.VOICE_RECOGNITION,
    SAMPLE_RATE,
    AudioFormat.CHANNEL_IN_MONO,
    AudioFormat.ENCODING_PCM_FLOAT,
    BUFFER_SECONDS * SAMPLE_RATE * Float.SIZE_BYTES
  )

  /** Holds the samples of the last [read]. */
  val samples = FloatArray(BUFFER_SECONDS * SAMPLE_RATE)

  fun start() {
    if (record.state == AudioRecord.STATE_INITIALIZED) record.startRecording()
    if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
      throw IOException("Could not open the microphone. Another app may be using it.")
    }
  }

  /** Waits for a third of a second of audio, then also takes everything else that is ready. Returns the count. */
  fun read(): Int {
    val first = check(record.read(samples, 0, MIN_SAMPLES, AudioRecord.READ_BLOCKING))
    return first + readReady(first)
  }

  /** Takes what is ready without waiting. */
  fun readReady(offset: Int = 0): Int =
    check(record.read(samples, offset, samples.size - offset, AudioRecord.READ_NON_BLOCKING))

  fun stop() = record.stop()

  fun release() = record.release()

  private fun check(result: Int): Int {
    if (result < 0) throw IOException("The microphone stopped working (error $result)")
    return result
  }

  private companion object {
    const val SAMPLE_RATE = 16_000
    const val BUFFER_SECONDS = 20
    const val MIN_SAMPLES = 5_120 // TinyASR streams in steps of 320 ms
  }
}
