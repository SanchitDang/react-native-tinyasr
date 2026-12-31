#import "Tinyasr.h"

#import "TinyasrEngine.h"
#import "TinyasrErrors.h"
#import "TinyasrMicrophone.h"
#import "TinyasrModelStore.h"

static NSString *notDownloaded(NSString *language)
{
  return [NSString
      stringWithFormat:@"The model for \"%@\" is not downloaded. Call downloadModel(\"%@\") first.", language, language];
}

@implementation Tinyasr {
  // TinyASR objects are not thread-safe, so everything that touches the engine runs on this one queue.
  dispatch_queue_t _engineQueue;
  dispatch_queue_t _downloadQueue;
  TinyasrEngine *_engine;
  TinyasrModelStore *_store;
  // The current session, from startListening until its last event was sent. Guarded by @synchronized(self).
  TinyasrMicrophone *_microphone;
}

- (instancetype)init
{
  if (self = [super init]) {
    _engineQueue = dispatch_queue_create(
        "com.tinyasr.engine",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    _downloadQueue = dispatch_queue_create(
        "com.tinyasr.download", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    _engine = [TinyasrEngine new];
    _store = [TinyasrModelStore new];
  }
  return self;
}

- (void)isDownloaded:(NSString *)name
              sha256:(NSString *)sha256
             resolve:(RCTPromiseResolveBlock)resolve
              reject:(RCTPromiseRejectBlock)reject
{
  dispatch_async(_downloadQueue, ^{
    resolve(@([self->_store hasFile:name sha256:sha256]));
  });
}

- (void)download:(NSString *)name
             url:(NSString *)url
          sha256:(NSString *)sha256
         resolve:(RCTPromiseResolveBlock)resolve
          reject:(RCTPromiseRejectBlock)reject
{
  __weak Tinyasr *weakSelf = self;
  dispatch_async(_downloadQueue, ^{
    NSError *error;
    BOOL ok = [self->_store download:name
                                 url:url
                              sha256:sha256
                          onProgress:^(int64_t received, int64_t total) {
                            [weakSelf emitOnDownloadProgress:@{
                              @"name" : name,
                              @"received" : @(received),
                              @"total" : @(total)
                            }];
                          }
                               error:&error];
    if (ok) {
      resolve(nil);
    } else {
      reject(@"E_DOWNLOAD", error.localizedDescription, error);
    }
  });
}

- (void)remove:(NSString *)name
        sha256:(NSString *)sha256
       resolve:(RCTPromiseResolveBlock)resolve
        reject:(RCTPromiseRejectBlock)reject
{
  dispatch_async(_downloadQueue, ^{
    [self->_store removeFile:name sha256:sha256];
    resolve(nil);
  });
}

- (void)transcribe:(NSString *)source
          language:(NSString *)language
             terms:(NSString *)terms
         modelName:(NSString *)modelName
       modelSha256:(NSString *)modelSha256
           vadName:(NSString *)vadName
         vadSha256:(NSString *)vadSha256
           resolve:(RCTPromiseResolveBlock)resolve
            reject:(RCTPromiseRejectBlock)reject
{
  if ([self rejectIfListening:reject]) {
    return;
  }
  dispatch_async(_engineQueue, ^{
    if (![self->_store hasFile:modelName sha256:modelSha256] || ![self->_store hasFile:vadName sha256:vadSha256]) {
      reject(@"E_TRANSCRIBE", notDownloaded(language), nil);
      return;
    }
    NSError *error;
    NSString *words = [self->_engine transcribe:source
                                          model:[self->_store pathForFile:modelName sha256:modelSha256]
                                            vad:[self->_store pathForFile:vadName sha256:vadSha256]
                                       language:language
                                          terms:terms
                                          error:&error];
    if (words != nil) {
      resolve(words);
    } else {
      reject(@"E_TRANSCRIBE", error.localizedDescription, error);
    }
  });
}

- (void)startListening:(NSString *)language
                 terms:(NSString *)terms
             modelName:(NSString *)modelName
           modelSha256:(NSString *)modelSha256
               vadName:(NSString *)vadName
             vadSha256:(NSString *)vadSha256
               resolve:(RCTPromiseResolveBlock)resolve
                reject:(RCTPromiseRejectBlock)reject
{
  TinyasrMicrophone *microphone = [TinyasrMicrophone new];
  @synchronized(self) {
    if ([self rejectIfListening:reject]) {
      return;
    }
    _microphone = microphone;
  }
  // Occupies the engine queue until the session ends.
  dispatch_async(_engineQueue, ^{
    __block BOOL started = NO;
    NSError *error;
    if (![self->_store hasFile:modelName sha256:modelSha256] || ![self->_store hasFile:vadName sha256:vadSha256]) {
      error = TinyasrError(notDownloaded(language));
    } else {
      error = [TinyasrMicrophone requestPermission];
    }
    if (error == nil) {
      [self->_engine listen:microphone
                      model:[self->_store pathForFile:modelName sha256:modelSha256]
                        vad:[self->_store pathForFile:vadName sha256:vadSha256]
                   language:language
                      terms:terms
                  onStarted:^{
                    started = YES;
                    resolve(nil);
                  }
                   onEvents:^(NSString *events) {
                     [self emitOnSpeech:@{@"events" : events}];
                   }
                      error:&error];
    }
    @synchronized(self) {
      self->_microphone = nil;
    }
    if (!started) {
      reject(@"E_LISTEN", error.localizedDescription, error);
    } else if (microphone.failure != nil) {
      [self emitOnListeningFailed:@{@"message" : microphone.failure.localizedDescription}];
    }
  });
}

- (void)stopListening:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  @synchronized(self) {
    [_microphone stop];
  }
  // Runs after the session, so every event has been sent before the promise resolves.
  dispatch_async(_engineQueue, ^{
    resolve(nil);
  });
}

- (BOOL)rejectIfListening:(RCTPromiseRejectBlock)reject
{
  @synchronized(self) {
    if (_microphone == nil) {
      return NO;
    }
  }
  reject(@"E_BUSY", @"Already listening. Call stopListening() first.", nil);
  return YES;
}

/// React Native calls this when the app reloads.
- (void)invalidate
{
  @synchronized(self) {
    [_microphone stop];
  }
}

- (void)unload:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  if ([self rejectIfListening:reject]) {
    return;
  }
  dispatch_async(_engineQueue, ^{
    [self->_engine unload];
    resolve(nil);
  });
}

- (std::shared_ptr<facebook::react::TurboModule>)getTurboModule:
    (const facebook::react::ObjCTurboModule::InitParams &)params
{
  return std::make_shared<facebook::react::NativeTinyasrSpecJSI>(params);
}

+ (NSString *)moduleName
{
  return @"Tinyasr";
}

@end
