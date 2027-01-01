#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Downloads, verifies and stores model files in app-private storage that is not backed up.
@interface TinyasrModelStore : NSObject

- (NSString *)pathForFile:(NSString *)name sha256:(NSString *)sha256;
- (BOOL)hasFile:(NSString *)name sha256:(NSString *)sha256;
- (void)removeFile:(NSString *)name sha256:(NSString *)sha256;

/// Blocks until the file is ready, or until soon after `isCancelled` starts to return YES. Don't call it on the main thread.
- (BOOL)download:(NSString *)name
             url:(NSString *)url
          sha256:(NSString *)sha256
     isCancelled:(BOOL (^)(void))isCancelled
      onProgress:(void (^)(int64_t received, int64_t total))onProgress
           error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
