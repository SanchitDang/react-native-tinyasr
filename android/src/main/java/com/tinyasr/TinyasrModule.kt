package com.tinyasr

import com.facebook.react.bridge.ReactApplicationContext

class TinyasrModule(reactContext: ReactApplicationContext) :
  NativeTinyasrSpec(reactContext) {

  override fun multiply(a: Double, b: Double): Double {
    return a * b
  }

  companion object {
    const val NAME = NativeTinyasrSpec.NAME
  }
}
