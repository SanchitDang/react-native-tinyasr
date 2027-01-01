#import <Foundation/Foundation.h>

@class TinyasrMicrophone;

NS_ASSUME_NONNULL_BEGIN

/// Decodes audio and runs TinyASR. Not thread-safe: use it from one serial queue only.
@interface TinyasrEngine : NSObject

/// Returns a JSON array of words, or nil and an error. Stops with an error soon after `isCancelled` starts to return
/// YES. `onProgress` gets numbers from 0 to 1, at most one per percent.
- (nullable NSString *)transcribe:(NSString *)source
                            model:(NSString *)modelPath
                              vad:(NSString *)vadPath
                         language:(NSString *)language
                            terms:(NSString *)terms
                      isCancelled:(BOOL (^)(void))isCancelled
                       onProgress:(void (^)(double progress))onProgress
                            error:(NSError **)error;

/// Transcribes the microphone until it is stopped or fails. `onEvents` gets JSON arrays of TinyASR events.
/// Returns NO if listening could not start.
- (BOOL)listen:(TinyasrMicrophone *)microphone
         model:(NSString *)modelPath
           vad:(NSString *)vadPath
      language:(NSString *)language
         terms:(NSString *)terms
     onStarted:(void (^)(void))onStarted
      onEvents:(void (^)(NSString *events))onEvents
         error:(NSError **)error;

/// Frees the loaded model.
- (void)unload;

@end

NS_ASSUME_NONNULL_END
