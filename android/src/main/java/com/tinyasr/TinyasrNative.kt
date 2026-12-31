package com.tinyasr

import java.nio.ByteBuffer

/** Functions of android/src/main/cpp/tinyasr_jni.cpp. Handles must be freed exactly once. */
internal object TinyasrNative {
  init {
    System.loadLibrary("tinyasr_jni")
  }

  external fun loadModels(modelPath: String, vadPath: String): Long
  external fun freeModels(models: Long)

  external fun startFile(models: Long, language: String, terms: ByteArray): Long
  external fun pushFile(file: Long, audio: FloatArray)
  external fun finishFile(file: Long)
  external fun nextWords(file: Long): ByteArray?
  external fun freeFile(file: Long)

  external fun startSession(models: Long, language: String, terms: ByteArray): Long
  external fun pushSession(session: Long, audio: FloatArray, count: Int): ByteArray?
  external fun finishSession(session: Long): ByteArray?
  external fun freeSession(session: Long)

  external fun useAllCores()
  external fun newConverter(sampleRate: Int, channels: Int): Long
  external fun convert(converter: Long, pcm: ByteBuffer, offset: Int, size: Int, isFloat: Boolean): FloatArray?
  external fun finishConverter(converter: Long): FloatArray
  external fun freeConverter(converter: Long)
}
