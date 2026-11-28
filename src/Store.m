#import "Store.h"

@implementation Store

+ (instancetype)shared {
    static Store *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[Store alloc] init]; });
    return s;
}

- (NSString *)supportDir {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *base = [fm URLForDirectory:NSApplicationSupportDirectory
                             inDomain:NSUserDomainMask
                    appropriateForURL:nil
                               create:YES
                                error:nil];
    NSURL *dir = [base URLByAppendingPathComponent:@"ServerBoxLite"];
    if (![fm fileExistsAtPath:dir.path]) {
        [fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return dir.path;
}

- (NSString *)serversFile { return [[self supportDir] stringByAppendingPathComponent:@"servers.json"]; }
- (NSString *)knownHostsPath { return [[self supportDir] stringByAppendingPathComponent:@"known_hosts"]; }

- (NSArray<Server *> *)loadServers {
    NSString *p = [self serversFile];
    NSData *d = [NSData dataWithContentsOfFile:p];
    if (!d) return @[];
    id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if (![obj isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *dict in obj) {
        if ([dict isKindOfClass:NSDictionary.class]) [out addObject:[Server fromDict:dict]];
    }
    return out;
}

- (void)saveServers:(NSArray<Server *> *)servers {
    NSMutableArray *arr = [NSMutableArray array];
    for (Server *s in servers) [arr addObject:[s toDict]];
    NSData *d = [NSJSONSerialization dataWithJSONObject:arr options:NSJSONWritingPrettyPrinted error:nil];
    if (!d) return;
    NSString *p = [self serversFile];
    [d writeToFile:p options:NSDataWritingAtomic error:nil];
    // Restrict to owner-only: the file contains base64 (not encrypted) credentials.
    [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @0600}
                                      ofItemAtPath:p error:nil];
}

@end
