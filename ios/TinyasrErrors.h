#import <Foundation/Foundation.h>

static inline NSError *TinyasrError(NSString *message)
{
  return [NSError errorWithDomain:@"Tinyasr" code:1 userInfo:@{NSLocalizedDescriptionKey : message}];
}
