#import <Foundation/Foundation.h>

/// The message of work that stopped because it was cancelled.
static NSString *const kTinyasrCancelled = @"Cancelled";

static inline NSError *TinyasrError(NSString *message)
{
  return [NSError errorWithDomain:@"Tinyasr" code:1 userInfo:@{NSLocalizedDescriptionKey : message}];
}
