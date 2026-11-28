#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <poll.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <unistd.h>
#import "AddSheetController.h"
#import "AppDelegate.h"
#import "Store.h"

typedef struct {
    int socketFD;
    int wakePipe[2];
    BOOL sendVNCBanner;
    pthread_t thread;
} MockService;

@interface AppDelegate (ConnectionFlowTesting)
- (void)addServer:(id)sender;
- (void)editSelectedServer;
@end

static NSUInteger gSaveCalls;
static NSString *gKnownHostsPath;

static void check(BOOL condition, NSString *message) {
    printf("%s: %s\n", condition ? "PASS" : "FAIL", message.UTF8String);
    fflush(stdout);
    if (!condition) _exit(1);
}

static void captureServerSave(id target, SEL selector, NSArray *servers) {
    (void)target;
    (void)selector;
    (void)servers;
    gSaveCalls++;
}

static NSString *testKnownHostsPath(id target, SEL selector) {
    (void)target;
    (void)selector;
    return gKnownHostsPath;
}

static void *serveConnections(void *context) {
    MockService *service = context;
    struct pollfd descriptors[2] = {
        {.fd = service->socketFD, .events = POLLIN},
        {.fd = service->wakePipe[0], .events = POLLIN},
    };
    while (poll(descriptors, 2, -1) >= 0) {
        if (descriptors[1].revents & POLLIN) break;
        if (!(descriptors[0].revents & POLLIN)) continue;
        int client = accept(service->socketFD, NULL, NULL);
        if (client < 0) continue;
        if (service->sendVNCBanner) {
            const char banner[] = "RFB 003.008\n";
            send(client, banner, sizeof(banner) - 1, 0);
        }
        close(client);
    }
    return NULL;
}

static NSInteger startMockService(MockService *service, BOOL sendVNCBanner) {
    service->socketFD = socket(AF_INET, SOCK_STREAM, 0);
    service->sendVNCBanner = sendVNCBanner;
    check(service->socketFD >= 0, @"create mock listener");
    check(pipe(service->wakePipe) == 0, @"create mock listener wake pipe");

    struct sockaddr_in address = {0};
    address.sin_len = sizeof(address);
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    address.sin_port = 0;
    check(bind(service->socketFD, (struct sockaddr *)&address, sizeof(address)) == 0,
          @"bind mock listener");
    check(listen(service->socketFD, 8) == 0, @"listen on mock service");

    socklen_t addressLength = sizeof(address);
    check(getsockname(service->socketFD, (struct sockaddr *)&address, &addressLength) == 0,
          @"read mock service port");
    check(pthread_create(&service->thread, NULL, serveConnections, service) == 0,
          @"start mock service thread");
    return ntohs(address.sin_port);
}

static void stopMockService(MockService *service) {
    const char wake = 1;
    check(write(service->wakePipe[1], &wake, sizeof(wake)) == sizeof(wake),
          @"signal mock listener shutdown");
    pthread_join(service->thread, NULL);
    close(service->socketFD);
    close(service->wakePipe[0]);
    close(service->wakePipe[1]);
}

static void pumpMainRunLoop(NSTimeInterval duration) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:duration];
    while ([deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode
                              beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.025]];
    }
}

static BOOL pumpUntil(NSTimeInterval timeout, BOOL (^condition)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while ([deadline timeIntervalSinceNow] > 0) {
        if (condition()) return YES;
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode
                              beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.025]];
    }
    return condition();
}

static NSTextField *fieldWithPlaceholder(NSView *content, NSString *placeholder) {
    for (NSView *view in content.subviews) {
        if ([view isKindOfClass:NSTextField.class] &&
            [((NSTextField *)view).placeholderString isEqualToString:placeholder])
            return (NSTextField *)view;
    }
    return nil;
}

static NSButton *buttonWithTitle(NSView *content, NSString *title) {
    for (NSView *view in content.subviews) {
        if ([view isKindOfClass:NSButton.class] &&
            [((NSButton *)view).title isEqualToString:title])
            return (NSButton *)view;
    }
    return nil;
}

static AddSheetController *beginAddSheet(AppDelegate *delegate) {
    [delegate addServer:nil];
    AddSheetController *sheet = [delegate valueForKey:@"connectionSheet"];
    check(sheet != nil, @"AppDelegate retains the active connection sheet");
    return sheet;
}

static void configureAndSave(AppDelegate *delegate, NSWindow *parent,
                             NSString *protocolName, NSInteger port) {
    NSUInteger originalCount = [[delegate valueForKey:@"servers"] count];
    AddSheetController *sheet = beginAddSheet(delegate);
    NSView *content = sheet.window.contentView;
    NSPopUpButton *protocol = nil, *auth = nil;
    NSTextField *host = fieldWithPlaceholder(content, @"server.example.com");
    NSTextField *user = fieldWithPlaceholder(content, @"root");
    NSTextField *keyPath = fieldWithPlaceholder(content, @"~/.ssh/id_ed25519");
    NSTextField *portField = nil, *result = nil, *name = nil;
    for (NSView *view in content.subviews) {
        if ([view isKindOfClass:NSPopUpButton.class]) {
            NSPopUpButton *popup = (NSPopUpButton *)view;
            if ([popup.itemTitles containsObject:@"VNC"]) protocol = popup;
            else auth = popup;
        } else if ([view isKindOfClass:NSTextField.class]) {
            NSTextField *field = (NSTextField *)view;
            if (NSEqualRects(field.frame, NSMakeRect(376, 405, 160, 26))) portField = field;
            if (NSEqualRects(field.frame, NSMakeRect(180, 72, 356, 40))) result = field;
            if (NSEqualRects(field.frame, NSMakeRect(24, 535, 512, 24))) name = field;
        }
    }
    NSButton *test = buttonWithTitle(content, @"Test Connection");
    NSButton *save = buttonWithTitle(content, @"Save Connection");
    check(protocol && auth && host && user && keyPath && portField && result && name && test && save,
          [NSString stringWithFormat:@"%@ form contains all required controls", protocolName]);

    if ([protocolName isEqualToString:@"RDP"] || [protocolName isEqualToString:@"VNC"]) {
        [protocol selectItemWithTitle:protocolName];
        [protocol sendAction:protocol.action to:protocol.target];
    } else {
        [auth selectItemAtIndex:1];
        [auth sendAction:auth.action to:auth.target];
        user.stringValue = NSUserName();
        keyPath.stringValue = [NSHomeDirectory() stringByAppendingPathComponent:
            @"Library/Application Support/ServerBoxLite/id_ed25519"];
    }
    NSInteger expectedDefault = [protocolName isEqualToString:@"RDP"] ? 3389
        : ([protocolName isEqualToString:@"VNC"] ? 5900 : 22);
    check(portField.integerValue == expectedDefault,
          [NSString stringWithFormat:@"%@ default port", protocolName]);

    name.stringValue = [NSString stringWithFormat:@"Test %@", protocolName];
    host.stringValue = @"";
    [save performClick:nil];
    check([[delegate valueForKey:@"servers"] count] == originalCount &&
          [result.stringValue containsString:@"host name"],
          [NSString stringWithFormat:@"%@ save rejects empty host", protocolName]);

    host.stringValue = @"127.0.0.1";
    portField.stringValue = @"70000";
    [save performClick:nil];
    check([[delegate valueForKey:@"servers"] count] == originalCount &&
          [result.stringValue containsString:@"valid port"],
          [NSString stringWithFormat:@"%@ save rejects invalid port", protocolName]);
    portField.stringValue = [NSString stringWithFormat:@"%ld", (long)port];

    [test performClick:nil];
    BOOL completed = pumpUntil(25, ^BOOL {
        return ![result.stringValue isEqualToString:@"Testing connection…"];
    });
    NSString *expectedResult = [protocolName isEqualToString:@"SSH"] ? @"Connected —"
        : ([protocolName isEqualToString:@"RDP"] ? @"RDP port is reachable."
                                                : @"VNC service detected.");
    check(completed && [result.stringValue hasPrefix:expectedResult],
          [NSString stringWithFormat:@"%@ Test Connection: %@", protocolName, result.stringValue]);

    [save performClick:nil];
    NSArray<Server *> *servers = [delegate valueForKey:@"servers"];
    check(servers.count == originalCount + 1, [NSString stringWithFormat:@"%@ saves exactly once", protocolName]);
    Server *saved = servers.lastObject;
    check([saved.protocol isEqualToString:protocolName] && saved.port == port &&
          [saved.host isEqualToString:@"127.0.0.1"],
          [NSString stringWithFormat:@"%@ saved settings are correct", protocolName]);
    check(pumpUntil(2, ^BOOL { return [delegate valueForKey:@"connectionSheet"] == nil; }),
          [NSString stringWithFormat:@"%@ sheet releases after save", protocolName]);
    pumpMainRunLoop(0.15);
    (void)parent;
}

static void stressCancel(AppDelegate *delegate, NSUInteger iterations) {
    for (NSUInteger i = 0; i < iterations; i++) {
        NSUInteger count = [[delegate valueForKey:@"servers"] count];
        AddSheetController *sheet = beginAddSheet(delegate);
        NSButton *cancel = buttonWithTitle(sheet.window.contentView, @"Cancel");
        check(cancel != nil, @"Cancel button exists");
        [cancel performClick:nil];
        check(pumpUntil(2, ^BOOL { return [delegate valueForKey:@"connectionSheet"] == nil; }),
              @"cancel releases active sheet");
        check([[delegate valueForKey:@"servers"] count] == count, @"cancel does not save a server");
    }
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

        gKnownHostsPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"sbl-known-hosts-%d", getpid()]];
        unlink(gKnownHostsPath.fileSystemRepresentation);
        Method saveMethod = class_getInstanceMethod(Store.class, @selector(saveServers:));
        Method hostsMethod = class_getInstanceMethod(Store.class, @selector(knownHostsPath));
        check(saveMethod && hostsMethod, @"Store test hooks found");
        method_setImplementation(saveMethod, (IMP)captureServerSave);
        method_setImplementation(hostsMethod, (IMP)testKnownHostsPath);

        NSWindow *parent = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 850, 620)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        [parent makeKeyAndOrderFront:nil];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        [delegate setValue:parent forKey:@"window"];
        [delegate setValue:[NSMutableArray array] forKey:@"servers"];
        [delegate setValue:[NSMutableArray array] forKey:@"filteredServers"];
        [delegate setValue:[NSMutableDictionary dictionary] forKey:@"stats"];
        [delegate setValue:[NSMutableSet set] forKey:@"probing"];
        [delegate setValue:[NSMutableDictionary dictionary] forKey:@"sessions"];
        [delegate setValue:@(-1) forKey:@"selectedIndex"];

        MockService rdpService = {0}, vncService = {0};
        NSInteger rdpPort = startMockService(&rdpService, NO);
        NSInteger vncPort = startMockService(&vncService, YES);
        configureAndSave(delegate, parent, @"SSH", 22);
        configureAndSave(delegate, parent, @"RDP", rdpPort);
        configureAndSave(delegate, parent, @"VNC", vncPort);
        check(gSaveCalls == 3, @"each protocol persists once");
        stressCancel(delegate, 20);
        check(gSaveCalls == 3, @"repeated cancel never persists");

        [delegate setValue:@(2) forKey:@"selectedIndex"];
        [delegate editSelectedServer];
        AddSheetController *editSheet = [delegate valueForKey:@"connectionSheet"];
        check(editSheet != nil, @"AppDelegate retains the edit sheet");
        NSTextField *editName = fieldWithPlaceholder(editSheet.window.contentView,
                                                      @"For example, Production server");
        check(editName != nil, @"edit sheet exposes the connection name");
        editName.stringValue = @"Edited VNC";
        [buttonWithTitle(editSheet.window.contentView, @"Save Connection") performClick:nil];
        check(gSaveCalls == 4 && [[delegate valueForKey:@"servers"] count] == 3,
              @"editing saves once without duplicating connection");
        check([((Server *)[[delegate valueForKey:@"servers"] objectAtIndex:2]).name
               isEqualToString:@"Edited VNC"], @"editing updates the existing connection");
        check(pumpUntil(2, ^BOOL { return [delegate valueForKey:@"connectionSheet"] == nil; }),
              @"edit sheet releases after save");

        pumpMainRunLoop(2.0);
        check(gSaveCalls == 4, @"stress run has no duplicate persistence");
        stopMockService(&rdpService);
        stopMockService(&vncService);
        unlink(gKnownHostsPath.fileSystemRepresentation);
        [parent close];
        printf("CONNECTION_FLOW_STRESS_OK\n");
        fflush(stdout);
        _exit(0);
    }
    return 1;
}
