// A Mac's own web client, as plain C calls that wait. It verifies certificates against the system's
// store and uses the proxy set there. Built with ARC; a call is an object kept by its number.
#import <Foundation/Foundation.h>
#include <stdint.h>
#include <stdlib.h>

/// How much may wait here before the server is asked to pause.
static const NSUInteger MOST_WAITING = 8 * 1024 * 1024;
/// Our own error, beside NSURLError's: a secure address led to one that is not.
static const NSInteger NOT_SECURE = -1;

@interface SpCall : NSObject <NSURLSessionDataDelegate>
@end

@implementation SpCall {
@public
    NSCondition *changed;
    NSURLSession *session;
    NSURLSessionDataTask *task;
    NSMutableData *waiting;
    NSUInteger taken; // of `waiting`
    int64_t status, length;
    NSInteger error;
    BOOL secure, answered, finished, paused;
}

- (void)URLSession:(NSURLSession *)s
              dataTask:(NSURLSessionDataTask *)t
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))go {
    [changed lock];
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) status = [(NSHTTPURLResponse *)response statusCode];
    length = response.expectedContentLength;
    answered = YES;
    [changed broadcast];
    [changed unlock];
    go(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)data {
    [changed lock];
    [waiting appendData:data];
    if (!paused && waiting.length - taken > MOST_WAITING) {
        paused = YES;
        [t suspend];
    }
    [changed broadcast];
    [changed unlock];
}

- (void)URLSession:(NSURLSession *)s
                          task:(NSURLSessionTask *)t
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))go {
    if (secure && [request.URL.scheme caseInsensitiveCompare:@"https"] != NSOrderedSame) {
        [changed lock];
        error = NOT_SECURE;
        [changed unlock];
        [t cancel];
        go(nil);
        return;
    }
    go(request);
}

// Never the person's own sign-ins, whoever asks for them. The server's certificate is checked as usual.
- (void)URLSession:(NSURLSession *)s
                   task:(NSURLSessionTask *)t
    didReceiveChallenge:(NSURLAuthenticationChallenge *)asked
      completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))go {
    BOOL trust = [asked.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust];
    go(trust ? NSURLSessionAuthChallengePerformDefaultHandling : NSURLSessionAuthChallengeRejectProtectionSpace, nil);
}

- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)wrong {
    [changed lock];
    if (wrong && error == 0) error = [wrong.domain isEqualToString:NSURLErrorDomain] ? wrong.code : NSURLErrorUnknown;
    finished = YES;
    [changed broadcast];
    [changed unlock];
}
@end

static NSString *text(const char *bytes, size_t len) {
    return [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
}

/// `host:port` of a proxy, or nothing for the one set in the system.
static NSDictionary *proxies(NSString *place) {
    NSRange colon = [place rangeOfString:@":" options:NSBackwardsSearch];
    NSString *host = colon.length ? [place substringToIndex:colon.location] : place;
    NSNumber *port = colon.length ? @([place substringFromIndex:colon.location + 1].integerValue) : @80;
    // CFNetwork's names. Those for https are only declared for a Mac, and all are plain text.
    return @{
        @"HTTPEnable" : @1, @"HTTPProxy" : host, @"HTTPPort" : port,
        @"HTTPSEnable" : @1, @"HTTPSProxy" : host, @"HTTPSPort" : port,
    };
}

/// Asks for `url`, with `Name: value` headers each ended by a zero, and waits until the answer begins.
/// The call's number, or 0 with an NSURLError in `why`.
uint64_t sp_net_open(const char *url, size_t url_len, const char *headers, size_t headers_len, const char *proxy,
                     size_t proxy_len, int32_t *why) {
    @autoreleasepool {
        NSString *address = text(url, url_len);
        NSURL *to = address ? [NSURL URLWithString:address] : nil;
        if (!to) {
            *why = NSURLErrorBadURL;
            return 0;
        }
        NSURLSessionConfiguration *how = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        how.HTTPShouldSetCookies = NO;
        how.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
        how.HTTPCookieStorage = nil;
        how.URLCredentialStorage = nil;
        how.URLCache = nil;
        how.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        how.TLSMinimumSupportedProtocolVersion = tls_protocol_version_TLSv12;
        how.timeoutIntervalForRequest = 60;
        if (proxy_len) how.connectionProxyDictionary = proxies(text(proxy, proxy_len));

        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:to];
        // The system would tell the person's languages, and count a packed answer by its unpacked bytes.
        [request setValue:@"*" forHTTPHeaderField:@"Accept-Language"];
        [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
        for (size_t from = 0, i = 0; i < headers_len; i++) {
            if (headers[i] != 0) continue;
            NSString *line = text(headers + from, i - from);
            NSRange colon = [line rangeOfString:@": "];
            if (colon.length)
                [request setValue:[line substringFromIndex:NSMaxRange(colon)]
                    forHTTPHeaderField:[line substringToIndex:colon.location]];
            from = i + 1;
        }

        SpCall *c = [SpCall new];
        c->changed = [NSCondition new];
        c->waiting = [NSMutableData new];
        c->secure = [to.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame;
        c->session = [NSURLSession sessionWithConfiguration:how delegate:c delegateQueue:nil];
        c->task = [c->session dataTaskWithRequest:request];
        [c->task resume];
        [c->changed lock];
        while (!c->answered && !c->finished) [c->changed wait];
        NSInteger error = c->answered ? 0 : c->error ? c->error : NSURLErrorBadServerResponse;
        [c->changed unlock];
        if (error) {
            [c->session invalidateAndCancel];
            *why = (int32_t)error;
            return 0;
        }
        return (uint64_t)CFBridgingRetain(c);
    }
}

static SpCall *call(uint64_t number) { return (__bridge SpCall *)(void *)number; }

int64_t sp_net_status(uint64_t number) { return call(number)->status; }
/// The answer's length, or below 0 when the server does not say.
int64_t sp_net_length(uint64_t number) { return call(number)->length; }

/// Waits for more of the answer. How many bytes came, 0 at its end, or an NSURLError below 0.
int64_t sp_net_read(uint64_t number, uint8_t *out, size_t room) {
    @autoreleasepool {
        SpCall *c = call(number);
        [c->changed lock];
        while (c->waiting.length == c->taken && !c->finished) [c->changed wait];
        NSUInteger n = MIN(c->waiting.length - c->taken, (NSUInteger)room);
        int64_t said = n ? (int64_t)n : c->error;
        [c->waiting getBytes:out range:NSMakeRange(c->taken, n)];
        c->taken += n;
        if (c->taken == c->waiting.length) {
            c->waiting.length = 0;
            c->taken = 0;
            if (c->paused) {
                c->paused = NO;
                [c->task resume];
            }
        }
        [c->changed unlock];
        return said;
    }
}

void sp_net_close(uint64_t number) {
    @autoreleasepool {
        SpCall *c = CFBridgingRelease((void *)number);
        // The session holds its delegate until it is told to stop.
        [c->session invalidateAndCancel];
    }
}

/// An environment variable: how many bytes, or -1 when there is none or it does not fit.
int32_t sp_net_variable(const char *name, size_t len, uint8_t *out, size_t room) {
    @autoreleasepool {
        const char *value = getenv(text(name, len).UTF8String);
        if (!value) return -1;
        size_t n = strlen(value);
        if (n > room) return -1;
        memcpy(out, value, n);
        return (int32_t)n;
    }
}
