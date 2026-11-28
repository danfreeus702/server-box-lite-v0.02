#import <Foundation/Foundation.h>

#pragma mark - Server model

@interface Server : NSObject
@property (copy) NSString *uid;
@property (copy) NSString *protocol;
@property (copy) NSString *name;
@property (copy) NSString *host;
@property (nonatomic) NSInteger port;
@property (copy) NSString *user;
@property (nonatomic) BOOL usePassword;      // YES = password auth, NO = key auth
@property (copy) NSString *keyPath;          // optional identity file (key auth)
@property (copy) NSString *password;         // stored base64 in servers.json (0600)
@property (copy) NSString *keyPassphrase;    // stored base64
- (NSString *)passwordPlain;
- (NSString *)passphrasePlain;
- (void)setPasswordPlain:(NSString *)p;
- (void)setPassphrasePlain:(NSString *)p;
- (NSDictionary *)toDict;
+ (instancetype)fromDict:(NSDictionary *)d;
@end

#pragma mark - Probe results

@interface ServerStats : NSObject
@property (nonatomic) BOOL online;
@property (copy) NSString *err;              // error message when offline
@property (copy) NSString *hostLabel;        // remote hostname
@property (copy) NSString *osLabel;          // e.g. "Linux 5.15.0"
@property (copy) NSString *uptimeLabel;
@property (nonatomic) NSInteger cores;
@property (nonatomic) double load1, load5, load15;
@property (nonatomic) double cpuPercent;     // 0..100
@property (nonatomic) unsigned long long memTotal, memUsed;
@property (nonatomic) unsigned long long swapTotal, swapUsed;
@property (nonatomic) unsigned long long networkRxBytesPerSecond;
@property (nonatomic) unsigned long long networkTxBytesPerSecond;
@property (nonatomic) BOOL networkRateAvailable;
// disk entries: dict with keys total, used (bytes), mount (string)
@property (copy) NSArray<NSDictionary *> *disks;
@property (nonatomic) BOOL partial;          // some fields missing
@end

static inline NSString *SBFormatBytes(unsigned long long b) {
    if (b >= 1099511627776ULL) return [NSString stringWithFormat:@"%.1f TiB", b / 1099511627776.0];
    if (b >= 1073741824ULL)    return [NSString stringWithFormat:@"%.1f GiB", b / 1073741824.0];
    if (b >= 1048576ULL)       return [NSString stringWithFormat:@"%.0f MiB", b / 1048576.0];
    if (b >= 1024ULL)          return [NSString stringWithFormat:@"%.0f KiB", b / 1024.0];
    return [NSString stringWithFormat:@"%llu B", b];
}

static inline NSString *SBB64Enc(NSString *s) {
    if (!s || !s.length) return @"";
    return [[s dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
}

static inline NSString *SBB64Dec(NSString *s) {
    if (!s || !s.length) return @"";
    NSData *d = [[NSData alloc] initWithBase64EncodedString:s options:0];
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"";
}
