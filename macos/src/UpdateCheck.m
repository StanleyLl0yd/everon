#import "UpdateCheck.h"
#import "UpdateManifest.h"

static const NSUInteger responseLimit = 512 * 1024;

@interface EveronReleaseRequest : NSObject <NSURLSessionDataDelegate>
@property(nonatomic, strong) NSMutableData *data;
@property(nonatomic, copy) void (^completion)(NSString * _Nullable);
@property(nonatomic) BOOL accepted;
@end

@implementation EveronReleaseRequest

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
    newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler {
    (void)session; (void)task; (void)response; (void)request;
    completionHandler(nil);
}
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential * _Nullable))completionHandler {
    (void)session;
    BOOL trust = [challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust];
    completionHandler(trust ? NSURLSessionAuthChallengePerformDefaultHandling : NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential * _Nullable))completionHandler {
    (void)task;
    [self URLSession:session didReceiveChallenge:challenge completionHandler:completionHandler];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    (void)session; (void)task;
    self.accepted = [response isKindOfClass:NSHTTPURLResponse.class] &&
        [(NSHTTPURLResponse *)response statusCode] == 200 &&
        (response.expectedContentLength < 0 || response.expectedContentLength <= (long long)responseLimit);
    completionHandler(self.accepted ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session;
    if (!self.accepted || data.length > responseLimit - self.data.length) {
        self.accepted = NO;
        [task cancel];
        return;
    }
    [self.data appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)task;
    NSString *version = !error && self.accepted ? EveronParseLatestRelease(self.data) : nil;
    void (^completion)(NSString * _Nullable) = self.completion;
    self.completion = nil;
    if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(version); });
    [session finishTasksAndInvalidate];
}
@end

void EveronFetchLatestRelease(void (^completion)(NSString * _Nullable)) {
    EveronReleaseRequest *delegate = [EveronReleaseRequest new];
    delegate.data = [NSMutableData data];
    delegate.completion = completion;
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.timeoutIntervalForRequest = 10;
    configuration.timeoutIntervalForResource = 30;
    configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    configuration.URLCache = nil;
    configuration.HTTPCookieStorage = nil;
    configuration.URLCredentialStorage = nil;
    configuration.HTTPShouldSetCookies = NO;
    configuration.HTTPAdditionalHeaders = @{@"Accept": @"application/vnd.github+json", @"User-Agent": @"Everon Update"};
    NSOperationQueue *queue = [NSOperationQueue new];
    queue.maxConcurrentOperationCount = 1;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration delegate:delegate delegateQueue:queue];
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/repos/StanleyLl0yd/everon/releases/latest"];
    [[session dataTaskWithURL:url] resume];
}
