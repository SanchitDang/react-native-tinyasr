// JNI layer between TinyasrEngine.kt and the TinyASR C API.
// All calls for one engine come from a single thread (see TinyasrModule.kt).
#include <jni.h>
#include <sched.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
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
class Resampler {
 public:
  explicit Resampler(int inputRate)
      : step_(static_cast<double>(inputRate) / kTargetRate),
        cutoff_(std::min(1.0, 1.0 / step_)),
        half_(static_cast<int>(std::ceil(kZeros / cutoff_))),
        input_(half_, 0.0f),
        position_(half_) {
    for (int i = 0; i <= kZeros * kSteps; i++) {
      const double x = static_cast<double>(i) / kSteps;
      const double sinc = i == 0 ? 1.0 : std::sin(kPi * x) / (kPi * x);
      kernel_.push_back(static_cast<float>(sinc * (0.5 + 0.5 * std::cos(kPi * x / kZeros))));
    }
    kernel_.push_back(0.0f);
  }

  void push(const std::vector<float> &samples, std::vector<float> &out) {
    if (step_ == 1.0) {
      out = samples;
      return;
    }
    input_.insert(input_.end(), samples.begin(), samples.end());
    run(out);
  }

  void finish(std::vector<float> &out) {
    out.clear();
    if (step_ == 1.0) return;
    input_.insert(input_.end(), half_, 0.0f);
    run(out);
  }

 private:
  static constexpr int kZeros = 16;
  static constexpr int kSteps = 256;

  void run(std::vector<float> &out) {
    out.clear();
    while (position_ + half_ < static_cast<double>(input_.size())) {
      const int first = std::max(0, static_cast<int>(std::ceil(position_ - half_)));
      const int last = static_cast<int>(std::floor(position_ + half_));
      double sum = 0;
      for (int i = first; i <= last; i++) {
        const double x = std::fabs(i - position_) * cutoff_ * kSteps;
        const int k = static_cast<int>(x);
        if (k >= kZeros * kSteps) continue;
        sum += input_[i] * (kernel_[k] + (x - k) * (kernel_[k + 1] - kernel_[k]));
      }
      out.push_back(static_cast<float>(sum * cutoff_));
      position_ += step_;
    }
    const int drop = static_cast<int>(position_) - half_;
    if (drop > 0) {
      const int n = std::min<int>(drop, static_cast<int>(input_.size()));
      input_.erase(input_.begin(), input_.begin() + n);
      position_ -= n;
    }
  }

  double step_;
  double cutoff_;
  int half_;
  std::vector<float> input_;
  double position_;
  std::vector<float> kernel_;
};

struct Transcription {
  tinyasr_file *file;
  Resampler resampler;
  int channels;
  std::vector<float> mono;
  std::vector<float> resampled;
};

}  // namespace

#define JNI(type, name) extern "C" JNIEXPORT type JNICALL Java_com_tinyasr_TinyasrEngine_##name

JNI(jlong, nativeLoad)(JNIEnv *env, jobject, jstring modelPath, jstring vadPath) {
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

JNI(void, nativeFree)(JNIEnv *, jobject, jlong models) {
  tinyasr_free(reinterpret_cast<tinyasr_models *>(models));
}

JNI(jlong, nativeStart)(JNIEnv *env, jobject, jlong models, jstring language, jint sampleRate, jint channels) {
  char error[512] = "Could not start the transcription";
  tinyasr_file *file = tinyasr_file_new(reinterpret_cast<tinyasr_models *>(models), Utf(env, language).get(), 0,
                                        error, sizeof error);
  if (file == nullptr) {
    throwError(env, error);
    return 0;
  }
  return reinterpret_cast<jlong>(new Transcription{file, Resampler(sampleRate), channels, {}, {}});
}

// pcm: a direct buffer of interleaved 16-bit or 32-bit float samples.
JNI(void, nativePush)(JNIEnv *env, jobject, jlong handle, jobject pcm, jint offset, jint bytes, jboolean isFloat) {
  auto *t = reinterpret_cast<Transcription *>(handle);
  const auto *data = static_cast<const uint8_t *>(env->GetDirectBufferAddress(pcm));
  if (data == nullptr) {
    throwError(env, "The audio buffer is not direct");
    return;
  }
  data += offset;
  const size_t width = isFloat ? sizeof(float) : sizeof(int16_t);
  const size_t frames = static_cast<size_t>(bytes) / (width * t->channels);
  t->mono.resize(frames);
  for (size_t i = 0; i < frames; i++) {
    float sum = 0;
    for (int c = 0; c < t->channels; c++) {
      const uint8_t *at = data + (i * t->channels + c) * width;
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
    t->mono[i] = sum / static_cast<float>(t->channels);
  }
  t->resampler.push(t->mono, t->resampled);
  tinyasr_file_push(t->file, t->resampled.data(), t->resampled.size());
}

JNI(void, nativeFinish)(JNIEnv *, jobject, jlong handle) {
  auto *t = reinterpret_cast<Transcription *>(handle);
  t->resampler.finish(t->resampled);
  tinyasr_file_push(t->file, t->resampled.data(), t->resampled.size());
  tinyasr_file_finish(t->file);
}

// The next piece as a UTF-8 JSON array of words, or null when more audio is needed.
JNI(jbyteArray, nativeNext)(JNIEnv *env, jobject, jlong handle) {
  return toBytes(env, tinyasr_file_next(reinterpret_cast<Transcription *>(handle)->file));
}

JNI(void, nativeEnd)(JNIEnv *, jobject, jlong handle) {
  auto *t = reinterpret_cast<Transcription *>(handle);
  tinyasr_file_free(t->file);
  delete t;
}
