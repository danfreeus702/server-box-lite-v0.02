// CLI test harness: exercises the real Probe pipeline without the GUI.
#import <Foundation/Foundation.h>
#import "Probe.h"
#import "Store.h"

int main(int argc, const char **argv) {
    @autoreleasepool {
        Server *s = [[Server alloc] init];
        s.name = @"test";
        NSString *protocol = argc > 1
            ? [[NSString stringWithUTF8String:argv[1]] uppercaseString] : @"SSH";
        s.protocol = protocol;
        s.host = argc > 2 ? [NSString stringWithUTF8String:argv[2]] : @"127.0.0.1";
        NSInteger defaultPort = [protocol isEqualToString:@"RDP"] ? 3389
            : ([protocol isEqualToString:@"VNC"] ? 5900 : 22);
        s.port = argc > 3 ? [[NSString stringWithUTF8String:argv[3]] integerValue] : defaultPort;
        NSString *sshUser = NSProcessInfo.processInfo.environment[@"SBL_TEST_SSH_USER"];
        s.user = [protocol isEqualToString:@"SSH"]
            ? (sshUser.length ? sshUser : NSUserName()) : @"";
        s.usePassword = NO;
        s.keyPath = [protocol isEqualToString:@"SSH"]
            ? [NSString stringWithFormat:@"%@/Library/Application Support/ServerBoxLite/id_ed25519", NSHomeDirectory()]
            : @"";
        s.keyPath = [s.keyPath stringByStandardizingPath];

        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        __block dispatch_semaphore_t semBlock = sem;
        [Probe probeServer:s done:^(ServerStats *st) {
            printf("online      : %d\n", st.online);
            printf("err         : %s\n", st.err.UTF8String ?: "-");
            printf("host        : %s\n", st.hostLabel.UTF8String ?: "-");
            printf("os          : %s\n", st.osLabel.UTF8String ?: "-");
            printf("uptime      : %s\n", st.uptimeLabel.UTF8String ?: "-");
            printf("cores       : %ld\n", (long)st.cores);
            printf("load        : %.2f %.2f %.2f\n", st.load1, st.load5, st.load15);
            printf("cpu %%       : %.1f\n", st.cpuPercent);
            printf("mem         : %s / %s\n", SBFormatBytes(st.memUsed).UTF8String, SBFormatBytes(st.memTotal).UTF8String);
            printf("swap        : %s / %s\n", SBFormatBytes(st.swapUsed).UTF8String, SBFormatBytes(st.swapTotal).UTF8String);
            if ([protocol isEqualToString:@"SSH"]) {
                printf("network     : %s\n", st.networkRateAvailable
                    ? [NSString stringWithFormat:@"RX %@/s, TX %@/s (aggregate)",
                       SBFormatBytes(st.networkRxBytesPerSecond),
                       SBFormatBytes(st.networkTxBytesPerSecond)].UTF8String
                    : "unavailable");
            }
            for (NSDictionary *d in st.disks)
                printf("disk %-10s: %s / %s\n", [d[@"mount"] UTF8String],
                       SBFormatBytes([d[@"used"] unsignedLongLongValue]).UTF8String,
                       SBFormatBytes([d[@"total"] unsignedLongLongValue]).UTF8String);
            BOOL success = st.online &&
                (![protocol isEqualToString:@"SSH"] || st.networkRateAvailable);
            dispatch_semaphore_signal(semBlock);
            exit(success ? 0 : 1);
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{ printf("TIMED OUT\n"); exit(1); });
        dispatch_main();   // drain the main queue so the completion block runs
    }
    return 0;
}
