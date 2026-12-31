#import <Foundation/Foundation.h>

#include <vector>

NS_ASSUME_NONNULL_BEGIN

/// Records mono 16 kHz float samples.
@interface TinyasrMicrophone : NSObject

/// Asks the user if needed. Returns nil if recording is allowed, otherwise the reason. Don't call it on the main thread.
+ (nullable NSError *)requestPermission;

- (BOOL)start:(NSError **)error;

/// Waits for at least `count` samples, then moves everything recorded so far into `samples`.
/// Returns early after `stop`, or when recording was interrupted.
- (void)read:(std::vector<float> &)samples atLeast:(size_t)count;

/// Ends recording. Safe to call from any thread, and more than once.
- (void)stop;

/// Gives the microphone back. Call it once, after the last `read`.
- (void)close;

@property(readonly) BOOL stopped;

/// Set when the system ended the recording, for example because of a phone call.
@property(readonly, nullable) NSError *failure;

@end

NS_ASSUME_NONNULL_END
