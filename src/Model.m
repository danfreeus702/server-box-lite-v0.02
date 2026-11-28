#import "Model.h"

@implementation Server
- (instancetype)init {
    if (self = [super init]) {
        _uid = [[NSUUID UUID] UUIDString];
        _protocol = @"SSH";
        _port = 22;
        _usePassword = YES;
        _name = @"";
        _host = @"";
        _user = @"root";
        _keyPath = @"";
        _password = @"";
        _keyPassphrase = @"";
    }
    return self;
}

- (NSString *)passwordPlain   { return SBB64Dec(_password); }
- (NSString *)passphrasePlain { return SBB64Dec(_keyPassphrase); }
- (void)setPasswordPlain:(NSString *)p    { _password = SBB64Enc(p); }
- (void)setPassphrasePlain:(NSString *)p  { _keyPassphrase = SBB64Enc(p); }

- (NSDictionary *)toDict {
    return @{
        @"uid":      _uid ?: @"",
        @"protocol": _protocol ?: @"SSH",
        @"name":     _name ?: @"",
        @"host":     _host ?: @"",
        @"port":     @(_port),
        @"user":     _user ?: @"",
        @"usePassword": @(_usePassword),
        @"keyPath":  _keyPath ?: @"",
        @"password": _password ?: @"",
        @"keyPassphrase": _keyPassphrase ?: @"",
    };
}

+ (instancetype)fromDict:(NSDictionary *)d {
    Server *s = [[Server alloc] init];
    if (d[@"uid"] && [d[@"uid"] length]) s.uid = d[@"uid"];
    s.protocol    = [d[@"protocol"] isKindOfClass:NSString.class] ? d[@"protocol"] : @"SSH";
    s.name        = [d[@"name"] isKindOfClass:NSString.class] ? d[@"name"] : @"";
    s.host        = [d[@"host"] isKindOfClass:NSString.class] ? d[@"host"] : @"";
    s.port        = [d[@"port"] respondsToSelector:@selector(integerValue)] ? [d[@"port"] integerValue] : 22;
    if (s.port <= 0 || s.port > 65535) s.port = 22;
    s.user        = [d[@"user"] isKindOfClass:NSString.class] ? d[@"user"] : @"root";
    s.usePassword = [d[@"usePassword"] boolValue];
    s.keyPath     = [d[@"keyPath"] isKindOfClass:NSString.class] ? d[@"keyPath"] : @"";
    s.password      = [d[@"password"] isKindOfClass:NSString.class] ? d[@"password"] : @"";
    s.keyPassphrase = [d[@"keyPassphrase"] isKindOfClass:NSString.class] ? d[@"keyPassphrase"] : @"";
    return s;
}
@end

@implementation ServerStats
- (instancetype)init {
    if (self = [super init]) {
        _disks = @[];
        _cores = -1;
    }
    return self;
}
@end
