#import "TinyasrModelStore.h"

#import <CommonCrypto/CommonDigest.h>
#import <zlib.h>

#include <vector>

#import "TinyasrErrors.h"

/// Runs one download and moves the result to `target`.
@interface TinyasrDownload : NSObject <NSURLSessionDownloadDelegate>
@property(nonatomic, copy) NSString *target;
@property(nonatomic, copy) void (^onProgress)(int64_t received, int64_t total);
@property(nonatomic, strong) dispatch_semaphore_t done;
@property(nonatomic, strong) NSError *error;
@end

@implementation TinyasrDownload

- (void)URLSession:(NSURLSession *)session
                 downloadTask:(NSURLSessionDownloadTask *)task
                 didWriteData:(int64_t)bytesWritten
            totalBytesWritten:(int64_t)received
    totalBytesExpectedToWrite:(int64_t)total
{
  self.onProgress(received, total);
}

- (void)URLSession:(NSURLSession *)session
                 downloadTask:(NSURLSessionDownloadTask *)task
    didFinishDownloadingToURL:(NSURL *)location
{
  NSInteger status = [(NSHTTPURLResponse *)task.response statusCode];
  if (status != 200) {
    self.error = TinyasrError(
        [NSString stringWithFormat:@"Download failed with HTTP %ld: %@", (long)status, task.originalRequest.URL]);
    return;
  }
  // The file is deleted when this method returns, so it must be moved now.
  NSError *error;
  [NSFileManager.defaultManager removeItemAtPath:self.target error:nil];
  if (![NSFileManager.defaultManager moveItemAtPath:location.path toPath:self.target error:&error]) {
    self.error = error;
  }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error
{
  if (error != nil) {
    self.error = error;
  }
  dispatch_semaphore_signal(self.done);
}

@end

@implementation TinyasrModelStore {
  NSString *_directory;
}

- (instancetype)init
{
  if (self = [super init]) {
    NSString *support =
        NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    _directory = [support stringByAppendingPathComponent:@"tinyasr"];
  }
  return self;
}

// The checksum is part of the name, so a new model version never reuses an old file.
- (NSString *)pathForFile:(NSString *)name sha256:(NSString *)sha256
{
  return [_directory
      stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@", name, [sha256 substringToIndex:12]]];
}

- (BOOL)hasFile:(NSString *)name sha256:(NSString *)sha256
{
  return [NSFileManager.defaultManager fileExistsAtPath:[self pathForFile:name sha256:sha256]];
}

- (void)removeFile:(NSString *)name sha256:(NSString *)sha256
{
  [NSFileManager.defaultManager removeItemAtPath:[self pathForFile:name sha256:sha256] error:nil];
}

- (BOOL)download:(NSString *)name
             url:(NSString *)url
          sha256:(NSString *)sha256
     isCancelled:(BOOL (^)(void))isCancelled
      onProgress:(void (^)(int64_t, int64_t))onProgress
           error:(NSError **)error
{
  if ([self hasFile:name sha256:sha256]) {
    return YES;
  }
  NSFileManager *files = NSFileManager.defaultManager;
  if (![files createDirectoryAtPath:_directory withIntermediateDirectories:YES attributes:nil error:error]) {
    return NO;
  }
  [[NSURL fileURLWithPath:_directory] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];

  NSString *target = [self pathForFile:name sha256:sha256];
  NSString *archive = [target stringByAppendingString:@".gz.part"];
  NSString *unpacked = [target stringByAppendingString:@".part"];
  BOOL ok = [self fetch:url to:archive isCancelled:isCancelled onProgress:onProgress error:error] &&
      [self unpack:archive to:unpacked name:name sha256:sha256 error:error] &&
      [files moveItemAtPath:unpacked toPath:target error:error];
  [files removeItemAtPath:archive error:nil];
  [files removeItemAtPath:unpacked error:nil];
  return ok;
}

- (BOOL)fetch:(NSString *)url
           to:(NSString *)target
  isCancelled:(BOOL (^)(void))isCancelled
   onProgress:(void (^)(int64_t, int64_t))onProgress
        error:(NSError **)error
{
  TinyasrDownload *download = [TinyasrDownload new];
  download.target = target;
  download.onProgress = onProgress;
  download.done = dispatch_semaphore_create(0);

  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
  // Without this, iOS may unpack the gzip itself and the checksum would not match.
  [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
  NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration
                                                        delegate:download
                                                   delegateQueue:nil];
  NSURLSessionTask *task = [session downloadTaskWithRequest:request];
  [task resume];
  BOOL cancelled = NO;
  while (dispatch_semaphore_wait(download.done, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC)) != 0) {
    if (!cancelled && isCancelled()) {
      cancelled = YES;
      [task cancel];
    }
  }
  [session finishTasksAndInvalidate];
  if (cancelled) {
    *error = TinyasrError(kTinyasrCancelled);
    return NO;
  }
  if (download.error != nil) {
    *error = download.error;
    return NO;
  }
  return YES;
}

- (BOOL)unpack:(NSString *)archive
            to:(NSString *)target
          name:(NSString *)name
        sha256:(NSString *)expected
         error:(NSError **)error
{
  NSData *data = [NSData dataWithContentsOfFile:archive options:NSDataReadingMappedIfSafe error:error];
  if (data == nil) {
    return NO;
  }
  unsigned char digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
  NSMutableString *actual = [NSMutableString string];
  for (unsigned char byte : digest) {
    [actual appendFormat:@"%02x", byte];
  }
  if (![actual isEqualToString:expected]) {
    *error = TinyasrError(
        [NSString stringWithFormat:@"Checksum mismatch for %@: expected %@, got %@", name, expected, actual]);
    return NO;
  }

  gzFile input = gzopen(archive.fileSystemRepresentation, "rb");
  FILE *output = fopen(target.fileSystemRepresentation, "wb");
  std::vector<char> buffer(256 * 1024);
  int count = -1;
  BOOL written = input != nullptr && output != nullptr;
  while (written && (count = gzread(input, buffer.data(), (unsigned)buffer.size())) > 0) {
    written = fwrite(buffer.data(), 1, (size_t)count, output) == (size_t)count;
  }
  if (input != nullptr) {
    gzclose(input);
  }
  if (output != nullptr) {
    written = fclose(output) == 0 && written;
  }
  if (!written || count != 0) {
    *error = TinyasrError([NSString stringWithFormat:@"Could not save %@. Is the storage full?", name]);
    return NO;
  }
  return YES;
}

@end
