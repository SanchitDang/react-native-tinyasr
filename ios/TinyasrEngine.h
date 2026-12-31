#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Decodes audio and runs TinyASR. Not thread-safe: use it from one serial queue only.
@interface TinyasrEngine : NSObject

/// Returns a JSON array of words, or nil and an error.
- (nullable NSString *)transcribe:(NSString *)source
                            model:(NSString *)modelPath
                              vad:(NSString *)vadPath
                         language:(NSString *)language
                            error:(NSError **)error;

/// Frees the loaded model.
- (void)unload;

@end

NS_ASSUME_NONNULL_END
