#import "TinyasrEngine.h"

#import <AVFoundation/AVFoundation.h>
#import <TinyasrCore/tinyasr.h>
#import <sys/sysctl.h>

#include <vector>

#import "TinyasrErrors.h"
#import "TinyasrMicrophone.h"

static const int kSampleRate = 16000;

static uint32_t performanceCores()
{
  int32_t count = 0;
  size_t size = sizeof(count);
  if (sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nullptr, 0) != 0 || count < 1) {
    return 1;
  }
  return (uint32_t)count;
}

// TinyASR uses this to notice when the phone can't keep up with live speech.
static double monotonicSeconds()
{
  return NSProcessInfo.processInfo.systemUptime;
}

/// Appends the words of every ready piece, joining the pieces' JSON arrays into one.
static void drain(tinyasr_file *file, NSMutableString *words, BOOL (^isCancelled)(void))
{
  while (!isCancelled()) {
    const char *piece = tinyasr_file_next(file);
    if (piece == nullptr) {
      return;
    }
    NSString *json = [@(piece) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (json.length <= 2) {
      continue;
    }
    if (words.length > 1) {
      [words appendString:@","];
    }
    [words appendString:[json substringWithRange:NSMakeRange(1, json.length - 2)]];
  }
}

@implementation TinyasrEngine {
  tinyasr_models *_models;
  NSString *_loadedModel;
}

- (void)dealloc
{
  tinyasr_free(_models);
}

- (void)unload
{
  tinyasr_free(_models);
  _models = nullptr;
  _loadedModel = nil;
}

- (NSString *)transcribe:(NSString *)source
                   model:(NSString *)modelPath
                     vad:(NSString *)vadPath
                language:(NSString *)language
                   terms:(NSString *)terms
             isCancelled:(BOOL (^)(void))isCancelled
              onProgress:(void (^)(double))onProgress
                   error:(NSError **)error
{
  if (![self load:modelPath vad:vadPath error:error]) {
    return nil;
  }
  AVAssetReader *reader = [self openAudio:source error:error];
  if (reader == nil) {
    return nil;
  }
  char message[512] = "Could not start the transcription";
  tinyasr_file *file = tinyasr_file_new(_models, language.UTF8String, 0, message, sizeof message);
  if (file == nullptr) {
    *error = TinyasrError(@(message));
    return nil;
  }
  tinyasr_file_set_context(file, terms.UTF8String, nullptr, nullptr, 0);

  NSMutableString *words = [NSMutableString stringWithString:@"["];
  const double duration = CMTimeGetSeconds(reader.asset.duration); // NaN if unknown
  size_t samples = 0;
  int percent = 0;
  std::vector<float> pending;
  while (!isCancelled()) {
    @autoreleasepool {
      CMSampleBufferRef sample = [reader.outputs.firstObject copyNextSampleBuffer];
      if (sample == nullptr) {
        break;
      }
      CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
      const size_t bytes = block == nullptr ? 0 : CMBlockBufferGetDataLength(block);
      const size_t before = pending.size();
      pending.resize(before + bytes / sizeof(float));
      if (bytes > 0) {
        CMBlockBufferCopyDataBytes(block, 0, bytes / sizeof(float) * sizeof(float), pending.data() + before);
      }
      CFRelease(sample);
      // About a second at a time: TinyASR gains nothing from smaller pieces.
      if (pending.size() >= kSampleRate) {
        tinyasr_file_push(file, pending.data(), pending.size());
        samples += pending.size();
        pending.clear();
        drain(file, words, isCancelled);
        const double progress = duration > 0 ? MIN(1, samples / (kSampleRate * duration)) : 0;
        if ((int)(progress * 100) > percent) {
          percent = (int)(progress * 100);
          onProgress(progress);
        }
      }
    }
  }

  NSString *result;
  if (isCancelled()) {
    [reader cancelReading];
  } else if (reader.status == AVAssetReaderStatusCompleted) {
    tinyasr_file_push(file, pending.data(), pending.size());
    tinyasr_file_finish(file);
    drain(file, words, isCancelled);
    [words appendString:@"]"];
    result = words;
  } else {
    *error = reader.error ?: TinyasrError([NSString stringWithFormat:@"Could not decode %@", source]);
  }
  tinyasr_file_free(file);
  if (isCancelled()) {
    *error = TinyasrError(kTinyasrCancelled);
    return nil;
  }
  return result;
}

- (BOOL)listen:(TinyasrMicrophone *)microphone
         model:(NSString *)modelPath
           vad:(NSString *)vadPath
      language:(NSString *)language
         terms:(NSString *)terms
     onStarted:(void (^)(void))onStarted
      onEvents:(void (^)(NSString *))onEvents
         error:(NSError **)error
{
  if (![self load:modelPath vad:vadPath error:error]) {
    return NO;
  }
  char message[512] = "Could not start listening";
  tinyasr_session *session =
      tinyasr_session_new(_models, language.UTF8String, monotonicSeconds, 0, 0, message, sizeof message);
  if (session == nullptr) {
    *error = TinyasrError(@(message));
    return NO;
  }
  tinyasr_session_set_context(session, terms.UTF8String, nullptr, nullptr, 0);
  const BOOL started = [microphone start:error];
  if (started) {
    onStarted();
    std::vector<float> samples;
    while (!microphone.stopped) {
      @autoreleasepool {
        [microphone read:samples atLeast:kSampleRate * 32 / 100]; // TinyASR streams in steps of 320 ms
        const char *events = tinyasr_session_push(session, samples.data(), samples.size());
        if (events != nullptr && strcmp(events, "[]") != 0) {
          onEvents(@(events));
        }
      }
    }
    // What was recorded while the last piece was being transcribed.
    [microphone read:samples atLeast:0];
    const char *events = tinyasr_session_push(session, samples.data(), samples.size());
    if (events != nullptr) {
      onEvents(@(events));
    }
    events = tinyasr_session_finish(session);
    if (events != nullptr) {
      onEvents(@(events));
    }
  }
  [microphone close];
  tinyasr_session_free(session);
  return started;
}

- (BOOL)load:(NSString *)modelPath vad:(NSString *)vadPath error:(NSError **)error
{
  if (_models != nullptr && [_loadedModel isEqualToString:modelPath]) {
    return YES;
  }
  [self unload];
  char message[512] = "Could not load the model";
  _models = tinyasr_load_file(
      modelPath.fileSystemRepresentation, vadPath.fileSystemRepresentation, message, sizeof message);
  if (_models == nullptr) {
    *error = TinyasrError(@(message));
    return NO;
  }
  tinyasr_set_threads(_models, performanceCores());
  _loadedModel = [modelPath copy];
  return YES;
}

/// Opens a file for reading as mono 16 kHz float samples. iOS does the mixing and resampling.
- (AVAssetReader *)openAudio:(NSString *)source error:(NSError **)error
{
  NSURL *url = [source hasPrefix:@"file://"] ? [NSURL URLWithString:source] : [NSURL fileURLWithPath:source];
  if (url == nil || ![NSFileManager.defaultManager isReadableFileAtPath:url.path]) {
    *error = TinyasrError([NSString stringWithFormat:@"Can't read the audio file: %@", source]);
    return nil;
  }
  AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
  __block AVAssetTrack *track;
  __block NSError *trackError;
  dispatch_semaphore_t loaded = dispatch_semaphore_create(0);
  [asset loadTracksWithMediaType:AVMediaTypeAudio
               completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *loadError) {
                 track = tracks.firstObject;
                 trackError = loadError;
                 dispatch_semaphore_signal(loaded);
               }];
  dispatch_semaphore_wait(loaded, DISPATCH_TIME_FOREVER);
  if (track == nil) {
    *error = trackError ?: TinyasrError([NSString stringWithFormat:@"No audio track found in %@", source]);
    return nil;
  }

  AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:error];
  if (reader == nil) {
    return nil;
  }
  AVAssetReaderTrackOutput *output =
      [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
                                                 outputSettings:@{
                                                   AVFormatIDKey : @(kAudioFormatLinearPCM),
                                                   AVSampleRateKey : @(kSampleRate),
                                                   AVNumberOfChannelsKey : @1,
                                                   AVLinearPCMBitDepthKey : @32,
                                                   AVLinearPCMIsFloatKey : @YES,
                                                   AVLinearPCMIsBigEndianKey : @NO,
                                                   AVLinearPCMIsNonInterleaved : @NO
                                                 }];
  output.alwaysCopiesSampleData = NO;
  [reader addOutput:output];
  if (![reader startReading]) {
    *error = reader.error ?: TinyasrError([NSString stringWithFormat:@"Could not decode %@", source]);
    return nil;
  }
  return reader;
}

@end
