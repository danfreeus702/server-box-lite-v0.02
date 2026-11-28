#import "Probe.h"
#import "Store.h"
#import <sys/socket.h>
#import <netdb.h>
#import <arpa/inet.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <sys/select.h>
#import <sys/time.h>
#import <string.h>
#import <stdlib.h>

#pragma mark - Remote probe script (POSIX sh, portable across Linux/macOS/BSD)

static NSString * const kProbeScript =
@"os=$(uname -s 2>/dev/null); r=$(uname -r 2>/dev/null); hn=$(hostname 2>/dev/null)\n"
@"echo \"__OS__${os} ${r}\"\n"
@"echo \"__HOST__${hn}\"\n"
@"echo \"__UPTIME__$(uptime 2>/dev/null)\"\n"
@"echo \"__CORES__$( (nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null) | head -n 1 )\"\n"
@"load=$(cat /proc/loadavg 2>/dev/null | cut -d' ' -f1-3)\n"
@"if [ -z \"$load\" ]; then load=$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | sed 's/^ *//'); fi\n"
@"echo \"__LOAD__${load}\"\n"
@"echo \"__PHYSMEM__$( (sysctl -n hw.memsize 2>/dev/null || sysctl -n hw.physmem 2>/dev/null) | head -n 1 )\"\n"
@"net_snapshot() {\n"
@"  if [ -r /proc/net/dev ]; then\n"
@"    awk 'NR > 2 {name=$1; sub(/:$/, \"\", name); if (name != \"lo\") {rx += $2; tx += $10}} END {if (NR > 2) printf \"%.0f %.0f\", rx, tx}' /proc/net/dev\n"
@"  elif command -v netstat >/dev/null 2>&1; then\n"
@"    netstat -ibn 2>/dev/null | awk '\n"
@"      NR == 1 {for (i=1; i<=NF; i++) {if ($i == \"Name\") n=i; if ($i == \"Network\") net=i; if ($i == \"Ibytes\") ib=i; if ($i == \"Obytes\") ob=i}; next}\n"
@"      n && net && ib && ob && $n !~ /^lo/ && $net ~ /Link/ {name=$n; sub(/\\*$/, \"\", name); rx[name]=$(ib); tx[name]=$(ob); count++}\n"
@"      END {for (name in rx) {r += rx[name]; t += tx[name]} if (count) printf \"%.0f %.0f\", r, t}'\n"
@"  fi\n"
@"}\n"
@"net_before=$(net_snapshot)\n"
@"if [ -r /proc/stat ]; then\n"
@"  l1=$(awk '/^cpu /{t=0; for(i=2;i<=NF;i++) t+=$i; print t, $5}' /proc/stat)\n"
@"  sleep 1\n"
@"  l2=$(awk '/^cpu /{t=0; for(i=2;i<=NF;i++) t+=$i; print t, $5}' /proc/stat)\n"
@"  echo \"__CPU__$(echo $l1 $l2 | awk '{d=$3-$1; if(d>0) printf \"%.1f\", ((d-($4-$2))*100.0)/d; else printf \"0.0\"}')\"\n"
@"else\n"
@"  echo \"__CPU__$(ps -A -o %cpu= 2>/dev/null | awk '{s+=$1} END{printf \"%.1f\", s+0}')\"\n"
@"  sleep 1\n"
@"fi\n"
@"net_after=$(net_snapshot)\n"
@"echo \"__NET__${net_before} ${net_after}\"\n"
@"if [ -r /proc/meminfo ]; then\n"
@"  if command -v free >/dev/null 2>&1; then\n"
@"    free -b 2>/dev/null | awk 'NR==2{a=($7!=\"\"?$7:$3); print \"__MEM__\"$2\" \"($2-a)}'\n"
@"    free -b 2>/dev/null | awk 'NR==3{print \"__SWAP__\"$2\" \"$3}'\n"
@"  else\n"
@"    awk '/^MemTotal/{t=$2*1024} /^MemAvailable/{a=$2*1024} END{if(t>0) print \"__MEM__\"t\" \"(t-a)}' /proc/meminfo\n"
@"    awk '/^SwapTotal/{t=$2*1024} /^SwapFree/{f=$2*1024} END{if(t>0) print \"__SWAP__\"t\" \"(t-f)}' /proc/meminfo\n"
@"  fi\n"
@"else\n"
@"  vm_stat 2>/dev/null | awk '\n"
@"    /page size/ {ps=$8} /Pages free/ {f=$3} /Pages speculative/ {sp=$3} /Pages active/ {ac=$3}\n"
@"    /Pages inactive/ {i=$3} /Pages wired down/ {w=$4} /Pages compressed/ {c=$3} /compressor/ {c=$5}\n"
@"    END {gsub(\"\\\\.\",\"\",ps); gsub(\"\\\\.\",\"\",f); gsub(\"\\\\.\",\"\",sp); gsub(\"\\\\.\",\"\",ac); gsub(\"\\\\.\",\"\",i); gsub(\"\\\\.\",\"\",w); gsub(\"\\\\.\",\"\",c);\n"
@"    print \"__VMSTAT__\" ps\" \"f\" \"sp\" \"ac\" \"i\" \"w\" \"c}'\n"
@"  su=$(sysctl -n vm.swapusage 2>/dev/null)\n"
@"  [ -n \"$su\" ] && echo \"__SWAPMAC__${su}\"\n"
@"fi\n"
@"df -P 2>/dev/null | awk 'NR>1 && $1!~/^(tmpfs|devtmpfs|udev|none|overlay|shm|squashfs)$/ && $2+0>1048576 && $6!~/^\\/System\\/Volumes\\/(VM|Update|Preboot|Recovery)/ {print \"__DF__\"$2\" \"$3\" \"$6}' | tail -n 4\n"
@"echo __DONE__\n";

#pragma mark - Parser

static void SBParseLine(NSString *line, ServerStats *st) {
    if (line.length < 3) return;
    static NSArray *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[@"__OS__", @"__HOST__", @"__UPTIME__", @"__CORES__", @"__LOAD__", @"__CPU__", @"__NET__",
                 @"__MEM__", @"__SWAP__", @"__VMSTAT__", @"__SWAPMAC__", @"__PHYSMEM__", @"__DONE__"];
    });
    NSString *key = nil;
    for (NSString *k in keys) {
        if ([line hasPrefix:k]) { key = k; break; }
    }
    if (!key) return;
    NSString *v = [[line substringFromIndex:key.length] stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([key isEqualToString:@"__OS__"]) {
        if (v.length) st.osLabel = v;
    } else if ([key isEqualToString:@"__HOST__"]) {
        if (v.length) { st.hostLabel = v; st.online = YES; }
    } else if ([key isEqualToString:@"__UPTIME__"]) {
        if (v.length) st.uptimeLabel = v;
    } else if ([key isEqualToString:@"__CORES__"]) {
        NSInteger c = v.integerValue;
        if (c > 0) st.cores = c;
    } else if ([key isEqualToString:@"__LOAD__"]) {
        NSArray *parts = [v componentsSeparatedByCharactersInSet:
                          [NSCharacterSet whitespaceCharacterSet]];
        parts = [parts filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF != ''"]];
        if (parts.count >= 1) st.load1 = [parts[0] doubleValue];
        if (parts.count >= 2) st.load5 = [parts[1] doubleValue];
        if (parts.count >= 3) st.load15 = [parts[2] doubleValue];
    } else if ([key isEqualToString:@"__CPU__"]) {
        double p = v.doubleValue;
        if (p >= 0 && p <= 10000) st.cpuPercent = MIN(p, 100.0);
    } else if ([key isEqualToString:@"__NET__"]) {
        NSArray<NSString *> *parts = [v componentsSeparatedByCharactersInSet:
                                      [NSCharacterSet whitespaceCharacterSet]];
        parts = [parts filteredArrayUsingPredicate:
                 [NSPredicate predicateWithFormat:@"SELF != ''"]];
        if (parts.count >= 4) {
            unsigned long long rxBefore = strtoull(parts[0].UTF8String, NULL, 10);
            unsigned long long txBefore = strtoull(parts[1].UTF8String, NULL, 10);
            unsigned long long rxAfter = strtoull(parts[2].UTF8String, NULL, 10);
            unsigned long long txAfter = strtoull(parts[3].UTF8String, NULL, 10);
            if (rxAfter >= rxBefore && txAfter >= txBefore) {
                st.networkRxBytesPerSecond = rxAfter - rxBefore;
                st.networkTxBytesPerSecond = txAfter - txBefore;
                st.networkRateAvailable = YES;
            }
        }
    } else if ([key isEqualToString:@"__MEM__"]) {
        NSArray *parts = [v componentsSeparatedByString:@" "];
        if (parts.count >= 2) {
            st.memTotal = [parts[0] longLongValue];
            st.memUsed  = [parts[1] longLongValue];
        }
    } else if ([key isEqualToString:@"__SWAP__"]) {
        NSArray *parts = [v componentsSeparatedByString:@" "];
        if (parts.count >= 2) {
            st.swapTotal = [parts[0] longLongValue];
            st.swapUsed  = [parts[1] longLongValue];
        }
    } else if ([key isEqualToString:@"__SWAPMAC__"]) {
        // e.g. "total = 2048.00M used = 1024.00M free = 1024.00M"
        static NSRegularExpression *re;
        static dispatch_once_t once2;
        dispatch_once(&once2, ^{
            re = [NSRegularExpression regularExpressionWithPattern:@"(total|used) = ([0-9.]+)([KMGTP])"
                                                           options:0 error:nil];
        });
        __block double total = 0, used = 0;
        [re enumerateMatchesInString:v options:0 range:NSMakeRange(0, v.length)
                          usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
            NSString *which = [v substringWithRange:[m rangeAtIndex:1]];
            double num = [[v substringWithRange:[m rangeAtIndex:2]] doubleValue];
            NSString *unit = [v substringWithRange:[m rangeAtIndex:3]];
            double mult = [unit isEqualToString:@"K"] ? 1024
                        : [unit isEqualToString:@"M"] ? 1048576
                        : [unit isEqualToString:@"G"] ? 1073741824
                        : [unit isEqualToString:@"T"] ? 1099511627776.0
                        : 1125899906842624.0;
            num *= mult;
            if ([which isEqualToString:@"total"]) total = num; else used = num;
        }];
        if (total > 0) { st.swapTotal = total; st.swapUsed = used; }
    } else if ([key isEqualToString:@"__VMSTAT__"]) {
        // "pagesize free speculative active inactive wired compressor" (page counts)
        NSArray *parts = [v componentsSeparatedByString:@" "];
        if (parts.count >= 7) {
            unsigned long long ps      = [parts[0] longLongValue];
            unsigned long long freeP   = [parts[1] longLongValue];
            unsigned long long specP   = [parts[2] longLongValue];
            unsigned long long activeP = [parts[3] longLongValue];
            unsigned long long wiredP  = [parts[5] longLongValue];
            unsigned long long compP   = [parts[6] longLongValue];
            if (ps > 0) {
                unsigned long long usedBytes = (activeP + wiredP + compP) * ps;
                if (st.memTotal > 0 && usedBytes > st.memTotal) usedBytes = st.memTotal;
                st.memUsed = usedBytes;
                if (st.memTotal == 0) st.memTotal = usedBytes + (freeP + specP) * ps;
            }
        }
    } else if ([key isEqualToString:@"__PHYSMEM__"]) {
        unsigned long long m = [v longLongValue];
        if (m > 0 && st.memTotal == 0) st.memTotal = m;
    }
}

static void SBAddDisk(ServerStats *st, unsigned long long total, unsigned long long used, NSString *mount) {
    if (total == 0) return;
    NSMutableArray *arr = st.disks ? [st.disks mutableCopy] : [NSMutableArray array];
    [arr addObject:@{@"total": @(total), @"used": @(used), @"mount": mount ?: @"/"}];
    st.disks = arr;
}

#pragma mark - SSH runner

@interface SBSSHRunner : NSObject
+ (NSString *)friendlyError:(NSString *)raw;
@end

@implementation SBSSHRunner

+ (void)runSSHForServer:(Server *)srv
                 script:(NSString *)scriptOrNil
              wantStats:(BOOL)wantStats
                timeout:(NSTimeInterval)timeout
                   done:(void (^)(ServerStats *))done {
    ServerStats *st = [[ServerStats alloc] init];
    st.disks = @[];

    NSString *kh = [[Store shared] knownHostsPath];

    NSMutableArray *args = [NSMutableArray array];
    [args addObjectsFromArray:@[
        @"-o", @"ConnectTimeout=8",
        @"-o", @"ServerAliveInterval=5",
        @"-o", @"ServerAliveCountMax=2",
        @"-o", @"StrictHostKeyChecking=accept-new",
        [NSString stringWithFormat:@"-oUserKnownHostsFile=%@", kh],
        @"-o", @"NumberOfPasswordPrompts=1",
        @"-o", @"LogLevel=ERROR",
        @"-p", [NSString stringWithFormat:@"%ld", (long)srv.port],
    ]];

    BOOL pw = srv.usePassword;
    NSString *askpass = [[NSBundle mainBundle] pathForResource:@"askpass" ofType:@"sh"];
    NSString *secret = nil;

    if (pw) {
        secret = [srv passwordPlain];
        [args addObjectsFromArray:@[@"-o", @"PreferredAuthentications=password,keyboard-interactive"]];
    } else {
        if (srv.keyPath.length) {
            [args addObjectsFromArray:@[@"-i", srv.keyPath, @"-o", @"IdentitiesOnly=yes"]];
        }
        [args addObjectsFromArray:@[@"-o", @"PreferredAuthentications=publickey"]];
        if ([srv passphrasePlain].length && askpass) {
            secret = [srv passphrasePlain];
        } else {
            [args addObjectsFromArray:@[@"-o", @"BatchMode=yes"]];
        }
    }

    [args addObject:[NSString stringWithFormat:@"%@@%@", srv.user, srv.host]];
    if (scriptOrNil) [args addObjectsFromArray:@[@"/bin/sh", @"-s"]];

    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/bin/ssh";
    task.arguments = args;

    NSMutableDictionary *env = [[[NSProcessInfo processInfo] environment] mutableCopy];
    if (secret && askpass) {
        env[@"SSH_ASKPASS"] = askpass;
        env[@"SSH_ASKPASS_REQUIRE"] = @"force";
        env[@"SB_PASS"] = secret;
        if (!env[@"DISPLAY"]) env[@"DISPLAY"] = @"none";
    }
    task.environment = env;

    NSPipe *outPipe = [NSPipe pipe];
    NSPipe *errPipe = [NSPipe pipe];
    task.standardOutput = outPipe;
    task.standardError = errPipe;

    if (scriptOrNil) {
        NSPipe *inPipe = [NSPipe pipe];
        task.standardInput = inPipe;
        NSData *scriptData = [scriptOrNil dataUsingEncoding:NSUTF8StringEncoding];
        [inPipe.fileHandleForWriting writeData:scriptData];
        [inPipe.fileHandleForWriting closeFile];
    }

    // 'lock' guards one-shot completion from the read queue and the watchdog.
    id lock = [[NSObject alloc] init];
    __block BOOL finished = NO;
    NSMutableData *outBuf = [NSMutableData data];
    NSMutableData *errBuf = [NSMutableData data];

    void (^complete)(void) = ^{
        BOOL should = NO;
        @synchronized(lock) { if (!finished) { finished = YES; should = YES; } }
        if (!should) return;

        NSString *outS = [[NSString alloc] initWithData:outBuf encoding:NSUTF8StringEncoding];
        NSString *errS = [[NSString alloc] initWithData:errBuf encoding:NSUTF8StringEncoding];

        if (wantStats) {
            for (NSString *line in [outS componentsSeparatedByString:@"\n"]) {
                if ([line hasPrefix:@"__DF__"]) {
                    NSString *rest = [[line substringFromIndex:6]
                        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                    NSArray *parts = [rest componentsSeparatedByString:@" "];
                    if (parts.count >= 3) {
                        unsigned long long total = [parts[0] longLongValue] * 1024ULL;
                        unsigned long long used  = [parts[1] longLongValue] * 1024ULL;
                        NSString *mount = [rest substringFromIndex:[(NSString *)parts[0] length] + 1 + [(NSString *)parts[1] length] + 1];
                        SBAddDisk(st, total, used, mount);
                    }
                } else {
                    SBParseLine(line, st);
                }
            }
            if (!st.online) st.err = [SBSSHRunner friendlyError:errS.length ? errS : @"no response"];
        } else {
            st.online = (outS.length > 0) || (task.terminationStatus == 0);
            if (!st.online) st.err = [SBSSHRunner friendlyError:errS.length ? errS : @"connection failed"];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(st); });
    };

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSData *o = nil, *e = nil;
        @try { o = [outPipe.fileHandleForReading readDataToEndOfFile]; } @catch (NSException *ex) {}
        if (o) [outBuf appendData:o];
        @try { e = [errPipe.fileHandleForReading readDataToEndOfFile]; } @catch (NSException *ex) {}
        if (e) [errBuf appendData:e];
        [task waitUntilExit];
        complete();
    });

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        BOOL shouldKill = NO;
        @synchronized(lock) { if (!finished) shouldKill = YES; }
        if (shouldKill) {
            [task terminate];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                BOOL shouldFinish = NO;
                @synchronized(lock) { if (!finished) shouldFinish = YES; }
                if (shouldFinish) {
                    [errBuf appendData:[@"timed out" dataUsingEncoding:NSUTF8StringEncoding]];
                    complete();
                }
            });
        }
    });

    @try {
        [task launch];
    } @catch (NSException *e) {
        [errBuf appendData:[[NSString stringWithFormat:@"ssh failed to launch: %@",
                             e.reason ?: e.name] dataUsingEncoding:NSUTF8StringEncoding]];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), complete);
    }
}

+ (NSString *)friendlyError:(NSString *)raw {
    NSArray *lines = [raw componentsSeparatedByCharactersInSet:
                      [NSCharacterSet newlineCharacterSet]];
    for (NSString *l in [lines reverseObjectEnumerator]) {
        NSString *t = [l stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceCharacterSet]];
        if (t.length > 2) {
            if ([t rangeOfString:@"Permission denied"].location != NSNotFound)
                return @"Permission denied (check user / password / key)";
            if ([t rangeOfString:@"Connection refused"].location != NSNotFound)
                return @"Connection refused (sshd running on that port?)";
            if ([t rangeOfString:@"timed out"].location != NSNotFound)
                return @"Connection timed out";
            if ([t rangeOfString:@"Could not resolve hostname"].location != NSNotFound)
                return @"Could not resolve hostname";
            if ([t rangeOfString:@"Host key verification failed"].location != NSNotFound)
                return @"Host key verification failed";
            return t;
        }
    }
    return @"unknown error";
}

@end

static int SBTCPConnect(NSString *host, NSInteger port) {
    if (!host.length || port <= 0 || port > 65535) return -1;
    struct addrinfo hints = {0}, *info = NULL;
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    NSString *portString = [NSString stringWithFormat:@"%ld", (long)port];
    if (getaddrinfo(host.UTF8String, portString.UTF8String, &hints, &info) != 0) return -1;

    int connectedFD = -1;
    for (struct addrinfo *ai = info; ai; ai = ai->ai_next) {
        int fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
        if (fd < 0) continue;
        int flags = fcntl(fd, F_GETFL, 0);
        if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
            close(fd);
            continue;
        }

        int rc = connect(fd, ai->ai_addr, ai->ai_addrlen);
        BOOL connected = rc == 0;
        if (rc < 0 && errno == EINPROGRESS) {
            fd_set writefds;
            FD_ZERO(&writefds);
            FD_SET(fd, &writefds);
            struct timeval tv = {.tv_sec = 3, .tv_usec = 0};
            if (select(fd + 1, NULL, &writefds, NULL, &tv) == 1) {
                int error = 0;
                socklen_t len = sizeof(error);
                if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &len) == 0 && error == 0)
                    connected = YES;
            }
        }
        if (connected && fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) == 0) {
            struct timeval timeout = {.tv_sec = 3, .tv_usec = 0};
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
            int noSigPipe = 1;
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, sizeof(noSigPipe));
            connectedFD = fd;
            break;
        }
        close(fd);
    }
    freeaddrinfo(info);
    return connectedFD;
}

static BOOL SBTCPReachable(NSString *host, NSInteger port, NSString *expectedBanner) {
    int fd = SBTCPConnect(host, port);
    if (fd < 0) return NO;
    BOOL reachable = YES;
    if (expectedBanner.length) {
        char banner[4];
        ssize_t count = recv(fd, banner, sizeof(banner), MSG_WAITALL);
        reachable = count == sizeof(banner) &&
            memcmp(banner, expectedBanner.UTF8String, sizeof(banner)) == 0;
    }
    close(fd);
    return reachable;
}

static BOOL SBRDPHandshake(NSString *host, NSInteger port) {
    static const uint8_t request[] = {
        0x03, 0x00, 0x00, 0x13,
        0x0e, 0xe0, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x01, 0x00, 0x08, 0x00, 0x0b, 0x00, 0x00, 0x00,
    };
    int fd = SBTCPConnect(host, port);
    if (fd < 0) return NO;

    size_t sent = 0;
    while (sent < sizeof(request)) {
        ssize_t count = send(fd, request + sent, sizeof(request) - sent, 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { close(fd); return NO; }
        sent += (size_t)count;
    }

    uint8_t packet[256];
    ssize_t headerBytes = recv(fd, packet, 4, MSG_WAITALL);
    if (headerBytes != 4 || packet[0] != 0x03 || packet[1] != 0x00) {
        close(fd);
        return NO;
    }
    size_t packetLength = ((size_t)packet[2] << 8) | packet[3];
    if (packetLength < 19 || packetLength > sizeof(packet)) {
        close(fd);
        return NO;
    }
    ssize_t bodyBytes = recv(fd, packet + 4, packetLength - 4, MSG_WAITALL);
    close(fd);
    if (bodyBytes != (ssize_t)(packetLength - 4)) return NO;
    return packet[4] == 0x0e && packet[5] == 0xd0 &&
        packet[11] == 0x02 && packet[13] == 0x08 && packet[14] == 0x00;
}

@implementation Probe

+ (void)probeServer:(Server *)srv done:(ProbeDone)done {
    if ([[srv.protocol uppercaseString] isEqualToString:@"RDP"]) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL reachable = SBRDPHandshake(srv.host, srv.port ?: 3389);
            dispatch_async(dispatch_get_main_queue(), ^{
                ServerStats *st = [[ServerStats alloc] init];
                st.online = reachable;
                st.hostLabel = srv.host;
                st.osLabel = @"RDP";
                st.err = reachable ? nil : @"RDP negotiation failed (not an RDP service or handshake rejected)";
                if (done) done(st);
            });
        });
        return;
    }
    if ([[srv.protocol uppercaseString] isEqualToString:@"VNC"]) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL reachable = SBTCPReachable(srv.host, srv.port ?: 5900, @"RFB ");
            dispatch_async(dispatch_get_main_queue(), ^{
                ServerStats *st = [[ServerStats alloc] init];
                st.online = reachable;
                st.hostLabel = srv.host;
                st.osLabel = @"VNC";
                st.err = reachable ? nil : @"VNC service did not return an RFB handshake";
                if (done) done(st);
            });
        });
        return;
    }
    [SBSSHRunner runSSHForServer:srv script:kProbeScript wantStats:YES timeout:20.0 done:done];
}

+ (void)testServer:(Server *)srv done:(ProbeDone)done {
    NSString *protocol = [srv.protocol uppercaseString];
    if ([protocol isEqualToString:@"RDP"] || [protocol isEqualToString:@"VNC"]) {
        [self probeServer:srv done:done];
        return;
    }
    [SBSSHRunner runSSHForServer:srv script:kProbeScript wantStats:YES timeout:20.0 done:done];
}

@end
