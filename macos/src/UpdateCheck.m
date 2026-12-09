#import "UpdateCheck.h"
#import "UpdateManifest.h"
#import <CommonCrypto/CommonDigest.h>

static const NSUInteger responseLimit = 512 * 1024;

@interface EveronReleaseRequest : NSObject <NSURLSessionDataDelegate>
@property(nonatomic, strong) NSMutableData *data;
@property(nonatomic, copy) void (^completion)(NSData * _Nullable);
@property(nonatomic) NSUInteger limit;
@property(nonatomic) BOOL allowAssetRedirect;
@property(nonatomic) BOOL redirected;
@property(nonatomic) BOOL accepted;
@end

BOOL EveronAllowedAssetRedirect(NSURL *url) {
    if (!url || ![url.scheme isEqualToString:@"https"] || url.user || url.password || url.port || url.fragment || url.path.length < 2) return NO;
    NSArray<NSString *> *hosts = @[@"release-assets.githubusercontent.com", @"objects.githubusercontent.com", @"github-releases.githubusercontent.com"];
    return [hosts containsObject:url.host];
}

@implementation EveronReleaseRequest

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
    newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler {
    (void)session; (void)task; (void)response;
    BOOL allowed = self.allowAssetRedirect && !self.redirected &&
        [request.HTTPMethod isEqualToString:@"GET"] && EveronAllowedAssetRedirect(request.URL);
    if (allowed) self.redirected = YES;
    completionHandler(allowed ? request : nil);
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
        (response.expectedContentLength < 0 || response.expectedContentLength <= (long long)self.limit);
    completionHandler(self.accepted ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session;
    if (!self.accepted || data.length > self.limit - self.data.length) {
        self.accepted = NO;
        [task cancel];
        return;
    }
    [self.data appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)task;
    NSData *result = !error && self.accepted ? [self.data copy] : nil;
    void (^completion)(NSData * _Nullable) = self.completion;
    self.completion = nil;
    if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
    [session finishTasksAndInvalidate];
}
@end

static NSURLSessionDataTask *fetchData(NSURL *url, NSUInteger limit, BOOL asset, void (^completion)(NSData * _Nullable)) {
    EveronReleaseRequest *delegate = [EveronReleaseRequest new];
    delegate.data = [NSMutableData data];
    delegate.completion = completion;
    delegate.limit = limit;
    delegate.allowAssetRedirect = asset;
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.timeoutIntervalForRequest = 10;
    configuration.timeoutIntervalForResource = 30;
    configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    configuration.URLCache = nil;
    configuration.HTTPCookieStorage = nil;
    configuration.URLCredentialStorage = nil;
    configuration.HTTPShouldSetCookies = NO;
    configuration.HTTPAdditionalHeaders = @{@"Accept": asset ? @"application/octet-stream" : @"application/vnd.github+json", @"User-Agent": @"Everon Update"};
    NSOperationQueue *queue = [NSOperationQueue new];
    queue.maxConcurrentOperationCount = 1;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration delegate:delegate delegateQueue:queue];
    NSURLSessionDataTask *task = [session dataTaskWithURL:url];
    [task resume];
    return task;
}

void EveronFetchLatestRelease(void (^completion)(NSString * _Nullable)) {
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/repos/StanleyLl0yd/everon/releases/latest"];
    fetchData(url, responseLimit, NO, ^(NSData * _Nullable data) {
        completion(data ? EveronParseLatestRelease(data) : nil);
    });
}

void EveronFetchVerifiedUpdate(NSString *currentVersion, void (^completion)(NSDictionary<NSString *, id> * _Nullable, BOOL)) {
    EveronFetchLatestRelease(^(NSString * _Nullable latest) {
        if (!latest) { completion(nil, NO); return; }
        if (!EveronVersionNewer(latest, currentVersion)) { completion(nil, YES); return; }
        NSString *base = [NSString stringWithFormat:@"https://github.com/StanleyLl0yd/everon/releases/download/v%@/", latest];
        NSURL *metadata = [NSURL URLWithString:[base stringByAppendingString:@"everon-update-v1.txt"]];
        NSURL *signature = [NSURL URLWithString:[base stringByAppendingString:@"everon-update-v1.sig"]];
        if (!metadata || !signature) { completion(nil, NO); return; }
        fetchData(metadata, 1024, YES, ^(NSData * _Nullable data) {
            if (!data) { completion(nil, NO); return; }
            fetchData(signature, 384, YES, ^(NSData * _Nullable signedData) {
                NSDictionary *manifest = signedData ? EveronAuthenticatePinnedManifest(data, signedData, currentVersion) : nil;
                BOOL valid = manifest && [manifest[@"version"] isEqualToString:latest];
                if (valid) {
                    NSMutableDictionary *offer = [manifest mutableCopy];
                    offer[@"manifestBytes"] = data;
                    offer[@"signatureBytes"] = signedData;
                    completion([offer copy], YES);
                } else completion(nil, NO);
            });
        });
    });
}

BOOL EveronMatchesUpdateAsset(NSData *data, NSUInteger expectedSize, NSString *expectedDigest) {
    if (!data || expectedSize == 0 || expectedSize > 32*1024*1024 || data.length != expectedSize || expectedDigest.length != 64) return NO;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    static const char digits[] = "0123456789abcdef";
    for (NSUInteger i = 0; i < sizeof(digest); i++) {
        if ([expectedDigest characterAtIndex:i*2] != digits[digest[i] >> 4] ||
            [expectedDigest characterAtIndex:i*2+1] != digits[digest[i] & 15]) return NO;
    }
    return YES;
}

NSURLSessionDataTask *EveronDownloadVerifiedUpdate(NSDictionary<NSString *, id> *offer, NSString *currentVersion, void (^completion)(NSData * _Nullable)) {
    // Authenticate the original envelope again before constructing a payload URL.
    id manifestBytes = offer[@"manifestBytes"], signatureBytes = offer[@"signatureBytes"];
    NSDictionary *verified = [manifestBytes isKindOfClass:NSData.class] && [signatureBytes isKindOfClass:NSData.class] ?
        EveronAuthenticatePinnedManifest(manifestBytes, signatureBytes, currentVersion) : nil;
    NSString *version = verified[@"version"];
    NSDictionary *asset = verified[@"assets"][@"macos-universal"];
    NSNumber *size = asset[@"size"];
    NSString *digest = asset[@"sha256"];
    if (![version isKindOfClass:NSString.class] || !EveronVersionNewer(version, @"0.0.0") ||
        ![size isKindOfClass:NSNumber.class] || ![digest isKindOfClass:NSString.class] ||
        size.unsignedLongLongValue == 0 || size.unsignedLongLongValue > 32*1024*1024 || digest.length != 64) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        return nil;
    }
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/StanleyLl0yd/everon/releases/download/v%@/Everon-macOS-universal.zip",version]];
    if (!url) { dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); }); return nil; }
    return fetchData(url, size.unsignedIntegerValue, YES, ^(NSData * _Nullable data) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            const unsigned char *bytes = data.bytes;
            BOOL valid = EveronMatchesUpdateAsset(data,size.unsignedIntegerValue,digest) &&
                data.length >= 4 && bytes[0] == 'P' && bytes[1] == 'K' && bytes[2] == 3 && bytes[3] == 4;
            dispatch_async(dispatch_get_main_queue(), ^{ completion(valid ? data : nil); });
        });
    });
}
