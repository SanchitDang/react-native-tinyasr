#import "TinyasrMicrophone.h"

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

#include <condition_variable>
#include <mutex>

#import "TinyasrErrors.h"

static const int kSampleRate = 16000;
static const int kBufferCount = 4;
static const UInt32 kBufferBytes = kSampleRate / 10 * sizeof(float); // 100 ms

@implementation TinyasrMicrophone {
  AudioQueueRef _queue;
  std::mutex _mutex;
  std::condition_variable _changed;
  std::vector<float> _recorded;
  BOOL _stopped;
  NSError *_failure;
  id _interruption;
}

+ (NSError *)requestPermission
{
  // Without this text iOS would end the app.
  if ([NSBundle.mainBundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"] == nil) {
    return TinyasrError(@"Add NSMicrophoneUsageDescription to Info.plist to use the microphone.");
  }
  __block BOOL allowed = NO;
  dispatch_semaphore_t answered = dispatch_semaphore_create(0);
  [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) {
    allowed = granted;
    dispatch_semaphore_signal(answered);
  }];
  dispatch_semaphore_wait(answered, DISPATCH_TIME_FOREVER);
  return allowed ? nil : TinyasrError(@"No permission to use the microphone.");
}

// An audio queue converts to our format and keeps working when headphones are plugged in or out.
static void onAudio(
    void *context,
    AudioQueueRef queue,
    AudioQueueBufferRef buffer,
    const AudioTimeStamp *,
    UInt32,
    const AudioStreamPacketDescription *)
{
  TinyasrMicrophone *self = (__bridge TinyasrMicrophone *)context;
  std::lock_guard<std::mutex> lock(self->_mutex);
  if (self->_stopped) {
    return;
  }
  const float *samples = static_cast<const float *>(buffer->mAudioData);
  self->_recorded.insert(self->_recorded.end(), samples, samples + buffer->mAudioDataByteSize / sizeof(float));
  AudioQueueEnqueueBuffer(queue, buffer, 0, nullptr);
  self->_changed.notify_all();
}

- (BOOL)start:(NSError **)error
{
  AVAudioSession *session = AVAudioSession.sharedInstance;
  if (![session setCategory:AVAudioSessionCategoryPlayAndRecord
                       mode:AVAudioSessionModeDefault
                    options:AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetoothHFP
                      error:error] ||
      ![session setActive:YES error:error]) {
    return NO;
  }
  __weak TinyasrMicrophone *weakSelf = self;
  _interruption = [NSNotificationCenter.defaultCenter
      addObserverForName:AVAudioSessionInterruptionNotification
                  object:session
                   queue:nil
              usingBlock:^(NSNotification *notification) {
                NSNumber *type = notification.userInfo[AVAudioSessionInterruptionTypeKey];
                if (type.unsignedIntegerValue == AVAudioSessionInterruptionTypeBegan) {
                  [weakSelf endWithFailure:TinyasrError(@"Another app or a call took over the microphone.")];
                }
              }];

  AudioStreamBasicDescription format = {};
  format.mSampleRate = kSampleRate;
  format.mFormatID = kAudioFormatLinearPCM;
  format.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
  format.mBitsPerChannel = 32;
  format.mChannelsPerFrame = 1;
  format.mFramesPerPacket = 1;
  format.mBytesPerFrame = sizeof(float);
  format.mBytesPerPacket = sizeof(float);
  OSStatus status = AudioQueueNewInput(&format, onAudio, (__bridge void *)self, nullptr, nullptr, 0, &_queue);
  for (int i = 0; status == noErr && i < kBufferCount; i++) {
    AudioQueueBufferRef buffer;
    status = AudioQueueAllocateBuffer(_queue, kBufferBytes, &buffer);
    if (status == noErr) {
      status = AudioQueueEnqueueBuffer(_queue, buffer, 0, nullptr);
    }
  }
  if (status == noErr) {
    status = AudioQueueStart(_queue, nullptr);
  }
  if (status != noErr) {
    *error = TinyasrError([NSString stringWithFormat:@"Could not open the microphone (error %d)", (int)status]);
    return NO;
  }
  return YES;
}

- (void)read:(std::vector<float> &)samples atLeast:(size_t)count
{
  samples.clear();
  std::unique_lock<std::mutex> lock(_mutex);
  _changed.wait(lock, [&] { return _stopped || _recorded.size() >= count; });
  samples.swap(_recorded);
}

- (void)stop
{
  [self endWithFailure:nil];
}

- (void)endWithFailure:(NSError *)failure
{
  std::lock_guard<std::mutex> lock(_mutex);
  if (_stopped) {
    return;
  }
  _stopped = YES;
  _failure = failure;
  _changed.notify_all();
}

- (BOOL)stopped
{
  std::lock_guard<std::mutex> lock(_mutex);
  return _stopped;
}

- (NSError *)failure
{
  std::lock_guard<std::mutex> lock(_mutex);
  return _failure;
}

- (void)close
{
  [self stop];
  if (_interruption != nil) {
    [NSNotificationCenter.defaultCenter removeObserver:_interruption];
    _interruption = nil;
  }
  if (_queue != nullptr) {
    AudioQueueDispose(_queue, true); // waits for a running onAudio
    _queue = nullptr;
  }
  [AVAudioSession.sharedInstance setActive:NO
                               withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
                                     error:nil];
}

@end
