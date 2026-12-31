// JNI layer between TinyasrNative.kt and the TinyASR C API.
// Models and files are used from the engine thread, converters from the decoder thread.
#include <jni.h>
#include <sched.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <numeric>
#include <string>
#include <vector>

#include "tinyasr.h"

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr int kTargetRate = 16000;

void throwError(JNIEnv *env, const char *message) {
  env->ThrowNew(env->FindClass("java/lang/RuntimeException"), message);
}

// Strings cross JNI as UTF-8 byte arrays: NewStringUTF only accepts "modified UTF-8".
jbyteArray toBytes(JNIEnv *env, const char *text) {
  if (text == nullptr) return nullptr;
  const auto length = static_cast<jsize>(strlen(text));
  jbyteArray bytes = env->NewByteArray(length);
  if (bytes != nullptr) env->SetByteArrayRegion(bytes, 0, length, reinterpret_cast<const jbyte *>(text));
  return bytes;
}

std::string fromBytes(JNIEnv *env, jbyteArray bytes) {
  std::string text(env->GetArrayLength(bytes), '\0');
  env->GetByteArrayRegion(bytes, 0, static_cast<jsize>(text.size()), reinterpret_cast<jbyte *>(text.data()));
  return text;
}

class Utf {
 public:
  Utf(JNIEnv *env, jstring s) : env_(env), s_(s), c_(s ? env->GetStringUTFChars(s, nullptr) : nullptr) {}
  ~Utf() { if (c_ != nullptr) env_->ReleaseStringUTFChars(s_, c_); }
  Utf(const Utf &) = delete;
  Utf &operator=(const Utf &) = delete;
  const char *get() const { return c_; }

 private:
  JNIEnv *env_;
  jstring s_;
  const char *c_;
};

// Pins this thread to the fastest cores, as tinyasr.h recommends. Returns their number, 0 if unknown.
int pinToBigCores() {
  int capacity[CPU_SETSIZE];
  int count = 0, max = 0, big = 0;
  for (; count < CPU_SETSIZE; count++) {
    char path[64];
    snprintf(path, sizeof path, "/sys/devices/system/cpu/cpu%d/cpu_capacity", count);
    FILE *f = fopen(path, "r");
    if (f == nullptr) break;
    if (fscanf(f, "%d", &capacity[count]) != 1) capacity[count] = 0;
    fclose(f);
    max = std::max(max, capacity[count]);
  }
  cpu_set_t set;
  CPU_ZERO(&set);
  for (int i = 0; i < count; i++) {
    if (max > 0 && capacity[i] * 10 >= max * 9) {
      CPU_SET(i, &set);
      big++;
    }
  }
  if (big > 0) sched_setaffinity(0, sizeof set, &set);
  return big;
}

// Streaming windowed-sinc resampler to 16 kHz. Low-passes when going down, so no aliasing.
// The rates' ratio is a fraction, so output samples fall on a fixed set of positions ("phases") between input
// samples. The filter for each phase is computed once.
class Resampler {
 public:
  explicit Resampler(int inputRate) {
    const int divisor = std::gcd(inputRate, kTargetRate);
    phases_ = kTargetRate / divisor;
    advance_ = inputRate / divisor;
    if (passthrough()) return;
    const double cutoff = std::min(1.0, static_cast<double>(kTargetRate) / inputRate);
    half_ = static_cast<int>(std::ceil(kZeros / cutoff));
    filters_.resize(static_cast<size_t>(phases_) * taps());
    for (int phase = 0; phase < phases_; phase++) {
      for (int i = 0; i < taps(); i++) {
        const double x = (i - (half_ - 1) - static_cast<double>(phase) / phases_) * cutoff;
        if (std::fabs(x) >= kZeros) continue;
        const double sinc = x == 0 ? 1.0 : std::sin(kPi * x) / (kPi * x);
        const double window = 0.5 + 0.5 * std::cos(kPi * x / kZeros);
        filters_[static_cast<size_t>(phase) * taps() + i] = static_cast<float>(sinc * window * cutoff);
      }
    }
    input_.assign(half_ - 1, 0.0f);
  }

  // Appends the resampled audio to out.
  void push(const std::vector<float> &samples, std::vector<float> &out) {
    if (passthrough()) {
      out.insert(out.end(), samples.begin(), samples.end());
      return;
    }
    input_.insert(input_.end(), samples.begin(), samples.end());
    size_t start = 0;  // first input sample under the filter
    while (start + taps() <= input_.size()) {
      out.push_back(dot(&input_[start], &filters_[static_cast<size_t>(phase_) * taps()], taps()));
      phase_ += advance_;
      start += phase_ / phases_;
      phase_ %= phases_;
    }
    // start is within input_: one step is always shorter than the filter.
    input_.erase(input_.begin(), input_.begin() + static_cast<std::ptrdiff_t>(start));
  }

  void finish(std::vector<float> &out) {
    if (!passthrough()) push(std::vector<float>(half_, 0.0f), out);
  }

 private:
  static constexpr int kZeros = 16;

  bool passthrough() const { return phases_ == 1 && advance_ == 1; }
  int taps() const { return 2 * half_; }

  static float dot(const float *a, const float *b, int n) {
#pragma clang fp reassociate(on) contract(fast)
    float sum = 0;
    for (int i = 0; i < n; i++) sum += a[i] * b[i];
    return sum;
  }

  int phases_ = 1;
  int advance_ = 1;
  int half_ = 0;
  int phase_ = 0;
  std::vector<float> filters_;
  std::vector<float> input_;
};

// TinyASR uses this to notice when the phone can't keep up with live speech.
double monotonicSeconds() {
  return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

// Turns decoded audio into mono 16 kHz samples.
struct Converter {
  Resampler resampler;
  int channels;
  std::vector<float> mono;
  std::vector<float> ready;
};

jfloatArray takeReady(JNIEnv *env, Converter *c) {
  const auto length = static_cast<jsize>(c->ready.size());
  jfloatArray audio = env->NewFloatArray(length);
  if (audio != nullptr) env->SetFloatArrayRegion(audio, 0, length, c->ready.data());
  c->ready.clear();
  return audio;
}

}  // namespace

#define JNI(type, name) extern "C" JNIEXPORT type JNICALL Java_com_tinyasr_TinyasrNative_##name

JNI(jlong, loadModels)(JNIEnv *env, jobject, jstring modelPath, jstring vadPath) {
  char error[512] = "Could not load the model";
  tinyasr_models *models =
      tinyasr_load_file(Utf(env, modelPath).get(), Utf(env, vadPath).get(), error, sizeof error);
  if (models == nullptr) {
    throwError(env, error);
    return 0;
  }
  tinyasr_set_threads(models, static_cast<uint32_t>(std::max(1, pinToBigCores())));
  return reinterpret_cast<jlong>(models);
}

JNI(void, freeModels)(JNIEnv *, jobject, jlong models) {
  tinyasr_free(reinterpret_cast<tinyasr_models *>(models));
}

JNI(jlong, startFile)(JNIEnv *env, jobject, jlong models, jstring language, jbyteArray terms) {
  char error[512] = "Could not start the transcription";
  tinyasr_file *file = tinyasr_file_new(reinterpret_cast<tinyasr_models *>(models), Utf(env, language).get(), 0,
                                        error, sizeof error);
  if (file == nullptr) throwError(env, error);
  tinyasr_file_set_context(file, fromBytes(env, terms).c_str(), nullptr, nullptr, 0);
  return reinterpret_cast<jlong>(file);
}

JNI(void, pushFile)(JNIEnv *env, jobject, jlong file, jfloatArray audio) {
  jfloat *samples = env->GetFloatArrayElements(audio, nullptr);
  if (samples == nullptr) return;
  tinyasr_file_push(reinterpret_cast<tinyasr_file *>(file), samples, env->GetArrayLength(audio));
  env->ReleaseFloatArrayElements(audio, samples, JNI_ABORT);
}

JNI(void, finishFile)(JNIEnv *, jobject, jlong file) {
  tinyasr_file_finish(reinterpret_cast<tinyasr_file *>(file));
}

// The next piece as a UTF-8 JSON array of words, or null when more audio is needed.
JNI(jbyteArray, nextWords)(JNIEnv *env, jobject, jlong file) {
  return toBytes(env, tinyasr_file_next(reinterpret_cast<tinyasr_file *>(file)));
}

JNI(void, freeFile)(JNIEnv *, jobject, jlong file) {
  tinyasr_file_free(reinterpret_cast<tinyasr_file *>(file));
}

JNI(jlong, startSession)(JNIEnv *env, jobject, jlong models, jstring language, jbyteArray terms) {
  char error[512] = "Could not start listening";
  // Low-CPU mode: without it, a budget phone falls behind live speech. Finished sentences get the same full pass.
  tinyasr_session *session = tinyasr_session_new(reinterpret_cast<tinyasr_models *>(models), Utf(env, language).get(),
                                                 monotonicSeconds, 0, 1, error, sizeof error);
  if (session == nullptr) throwError(env, error);
  tinyasr_session_set_context(session, fromBytes(env, terms).c_str(), nullptr, nullptr, 0);
  return reinterpret_cast<jlong>(session);
}

// Returns a UTF-8 JSON array of events (see tinyasr.h).
JNI(jbyteArray, pushSession)(JNIEnv *env, jobject, jlong session, jfloatArray audio, jint count) {
  jfloat *samples = env->GetFloatArrayElements(audio, nullptr);
  if (samples == nullptr) return nullptr;
  const char *events = tinyasr_session_push(reinterpret_cast<tinyasr_session *>(session), samples, count);
  env->ReleaseFloatArrayElements(audio, samples, JNI_ABORT);
  return toBytes(env, events);
}

JNI(jbyteArray, finishSession)(JNIEnv *env, jobject, jlong session) {
  return toBytes(env, tinyasr_session_finish(reinterpret_cast<tinyasr_session *>(session)));
}

JNI(void, freeSession)(JNIEnv *, jobject, jlong session) {
  tinyasr_session_free(reinterpret_cast<tinyasr_session *>(session));
}

// A new thread inherits the engine thread's pinning. The decoder calls this to leave the fast cores to TinyASR.
JNI(void, useAllCores)(JNIEnv *, jobject) {
  cpu_set_t set;
  CPU_ZERO(&set);
  for (int i = 0; i < CPU_SETSIZE; i++) CPU_SET(i, &set);
  sched_setaffinity(0, sizeof set, &set);
}

JNI(jlong, newConverter)(JNIEnv *, jobject, jint sampleRate, jint channels) {
  return reinterpret_cast<jlong>(new Converter{Resampler(sampleRate), channels, {}, {}});
}

// pcm: a direct buffer of interleaved 16-bit or 32-bit float samples.
// Returns audio once about a second is ready, otherwise null.
JNI(jfloatArray, convert)(JNIEnv *env, jobject, jlong converter, jobject pcm, jint offset, jint size, jboolean isFloat) {
  auto *c = reinterpret_cast<Converter *>(converter);
  const auto *data = static_cast<const uint8_t *>(env->GetDirectBufferAddress(pcm));
  if (data == nullptr) {
    throwError(env, "The audio buffer is not direct");
    return nullptr;
  }
  data += offset;
  const size_t width = isFloat ? sizeof(float) : sizeof(int16_t);
  const size_t frames = static_cast<size_t>(size) / (width * c->channels);
  c->mono.resize(frames);
  for (size_t i = 0; i < frames; i++) {
    float sum = 0;
    for (int channel = 0; channel < c->channels; channel++) {
      const uint8_t *at = data + (i * c->channels + channel) * width;
      if (isFloat) {
        float v;
        memcpy(&v, at, sizeof v);
        sum += v;
      } else {
        int16_t v;
        memcpy(&v, at, sizeof v);
        sum += static_cast<float>(v) / 32768.0f;
      }
    }
    c->mono[i] = sum / static_cast<float>(c->channels);
  }
  c->resampler.push(c->mono, c->ready);
  return c->ready.size() < kTargetRate ? nullptr : takeReady(env, c);
}

// The remaining audio.
JNI(jfloatArray, finishConverter)(JNIEnv *env, jobject, jlong converter) {
  auto *c = reinterpret_cast<Converter *>(converter);
  c->resampler.finish(c->ready);
  return takeReady(env, c);
}

JNI(void, freeConverter)(JNIEnv *, jobject, jlong converter) {
  delete reinterpret_cast<Converter *>(converter);
}
