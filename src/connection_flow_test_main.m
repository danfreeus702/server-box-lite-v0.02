#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <poll.h>
#include <math.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <unistd.h>
#import "AddSheetController.h"
#import "AppDelegate.h"
#import "Probe.h"
#import "Store.h"
#import "TerminalView.h"

typedef struct {
    int socketFD;
    int wakePipe[2];
    BOOL sendRDPHandshake;
    BOOL sendVNCBanner;
    pthread_t thread;
} MockService;

@interface AppDelegate (ConnectionFlowTesting)
- (void)applicationDidFinishLaunching:(NSNotification *)notification;
- (void)buildWindow;
- (void)buildMenu;
- (void)addServer:(id)sender;
- (void)editSelectedServer;
- (void)selectServer:(NSInteger)row;
- (void)searchChanged:(NSSearchField *)sender;
- (void)showAbout:(id)sender;
@end

static NSUInteger gSaveCalls;
static NSUInteger gRDPHandshakeCount;
static NSString *gKnownHostsPath;
static NSModalResponse gAlertResponse = NSAlertSecondButtonReturn;
static NSString *gLastAlertMessage;
static NSURL *gOpenedURL;
static BOOL gMockClientAvailable = YES;

static void check(BOOL condition, NSString *message) {
    printf("%s: %s\n", condition ? "PASS" : "FAIL", message.UTF8String);
    fflush(stdout);
    if (!condition) _exit(1);
}

static NSArray<Server *> *testLoadServers(id target, SEL selector) {
    (void)target;
    (void)selector;
    return @[];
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

static NSModalResponse testAlertRunModal(NSAlert *alert) {
    gLastAlertMessage = alert.messageText;
    return gAlertResponse;
}

static NSArray<NSURL *> *testApplicationHandlers(NSWorkspace *workspace, SEL selector,
                                                  NSURL *url) {
    (void)workspace;
    (void)selector;
    (void)url;
    return gMockClientAvailable ? @[[NSURL fileURLWithPath:@"/Applications/SBLTestClient.app"]]
                                : @[];
}

static BOOL testOpenURL(NSWorkspace *workspace, SEL selector, NSURL *url) {
    (void)workspace;
    (void)selector;
    gOpenedURL = url;
    return YES;
}

static NSInteger configuredPort(NSString *key, NSInteger fallback) {
    NSString *value = NSProcessInfo.processInfo.environment[key];
    return value.length ? value.integerValue : fallback;
}

static NSString *configuredSSHKeyPath(void) {
    return NSProcessInfo.processInfo.environment[@"SBL_TEST_SSH_KEY_PATH"]
        ?: [NSHomeDirectory() stringByAppendingPathComponent:
            @"Library/Application Support/ServerBoxLite/id_ed25519"];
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
        if (service->sendRDPHandshake) {
            static const uint8_t request[] = {
                0x03, 0x00, 0x00, 0x13,
                0x0e, 0xe0, 0x00, 0x00, 0x00, 0x00, 0x00,
                0x01, 0x00, 0x08, 0x00, 0x0b, 0x00, 0x00, 0x00,
            };
            static const uint8_t response[] = {
                0x03, 0x00, 0x00, 0x13,
                0x0e, 0xd0, 0x00, 0x00, 0x00, 0x00, 0x00,
                0x02, 0x00, 0x08, 0x00, 0x01, 0x00, 0x00, 0x00,
            };
            uint8_t received[sizeof(request)];
            if (recv(client, received, sizeof(received), MSG_WAITALL) == sizeof(received) &&
                memcmp(received, request, sizeof(request)) == 0) {
                send(client, response, sizeof(response), 0);
                __sync_fetch_and_add(&gRDPHandshakeCount, 1);
            }
        } else if (service->sendVNCBanner) {
            const char banner[] = "RFB 003.008\n";
            send(client, banner, sizeof(banner) - 1, 0);
        }
        close(client);
    }
    return NULL;
}

static NSInteger startMockService(MockService *service, BOOL sendRDPHandshake,
                                  BOOL sendVNCBanner) {
    service->socketFD = socket(AF_INET, SOCK_STREAM, 0);
    service->sendRDPHandshake = sendRDPHandshake;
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

static NSButton *buttonWithTitleInTree(NSView *view, NSString *title) {
    if ([view isKindOfClass:NSButton.class] &&
        [((NSButton *)view).title isEqualToString:title])
        return (NSButton *)view;
    for (NSView *child in view.subviews) {
        NSButton *button = buttonWithTitleInTree(child, title);
        if (button) return button;
    }
    return nil;
}

static NSButton *buttonWithTooltipInTree(NSView *view, NSString *tooltip) {
    if ([view isKindOfClass:NSButton.class] &&
        [((NSButton *)view).toolTip isEqualToString:tooltip])
        return (NSButton *)view;
    for (NSView *child in view.subviews) {
        NSButton *button = buttonWithTooltipInTree(child, tooltip);
        if (button) return button;
    }
    return nil;
}

static NSInteger indexOfProtocol(NSArray<Server *> *servers, NSString *protocol) {
    for (NSInteger i = 0; i < (NSInteger)servers.count; i++) {
        if ([[servers[i].protocol uppercaseString] isEqualToString:protocol]) return i;
    }
    return NSNotFound;
}

static NSMenu *submenuWithTitle(NSString *title) {
    for (NSMenuItem *item in NSApp.mainMenu.itemArray) {
        if ([item.submenu.title isEqualToString:title]) return item.submenu;
    }
    return nil;
}

@interface KeyCaptureSession : TerminalSession
@property (strong) NSMutableString *capturedInput;
@end

@implementation KeyCaptureSession
- (instancetype)init {
    if (self = [super init]) _capturedInput = [NSMutableString string];
    return self;
}
- (BOOL)isRunning { return YES; }
- (void)writeString:(NSString *)string { [_capturedInput appendString:string]; }
@end

static NSEvent *keyEvent(unichar key, unsigned short keyCode,
                         NSEventModifierFlags modifiers) {
    NSString *characters = [NSString stringWithCharacters:&key length:1];
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                       modifierFlags:modifiers timestamp:0 windowNumber:0 context:nil
                          characters:characters charactersIgnoringModifiers:characters
                           isARepeat:NO keyCode:keyCode];
}

static void testTerminalKeyEvents(void) {
    KeyCaptureSession *session = [[KeyCaptureSession alloc] init];
    TermTextView *view = [[TermTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 120)];
    view.session = session;
    [view keyDown:keyEvent('\r', 36, 0)];
    [view keyDown:keyEvent('x', 123, 0)];
    [view keyDown:keyEvent('c', 8, NSEventModifierFlagControl)];
    check([session.capturedInput isEqualToString:@"\r\x1b[D\x03"],
          @"terminal forwards Enter, arrow keys, and Control-C");
}

static AddSheetController *beginAddSheet(AppDelegate *delegate) {
    NSWindow *window = [delegate valueForKey:@"window"];
    NSButton *add = buttonWithTooltipInTree(window.contentView, @"Add server");
    check(add != nil, @"main Add button exists");
    [add performClick:nil];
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
    if ([protocolName isEqualToString:@"SSH"]) {
        BOOL usernameLabelFound = NO;
        for (NSView *view in content.subviews) {
            if ([view isKindOfClass:NSTextField.class] &&
                [((NSTextField *)view).stringValue isEqualToString:@"Username"])
                usernameLabelFound = YES;
        }
        check(usernameLabelFound, @"SSH field label is the single word Username");
    }

    if ([protocolName isEqualToString:@"RDP"] || [protocolName isEqualToString:@"VNC"]) {
        [protocol selectItemWithTitle:protocolName];
        [protocol sendAction:protocol.action to:protocol.target];
    } else {
        [auth selectItemAtIndex:1];
        [auth sendAction:auth.action to:auth.target];
        user.stringValue = NSProcessInfo.processInfo.environment[@"SBL_TEST_SSH_USER"]
            ?: NSUserName();
        keyPath.stringValue = configuredSSHKeyPath();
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
        : ([protocolName isEqualToString:@"RDP"] ? @"RDP server responded."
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

static void testPasswordAuthForm(void) {
    AddSheetController *sheet = [[AddSheetController alloc] initWithServer:nil];
    NSView *content = sheet.window.contentView;
    NSTextField *host = fieldWithPlaceholder(content, @"server.example.com");
    NSSecureTextField *password = nil;
    NSTextField *keyPath = fieldWithPlaceholder(content, @"~/.ssh/id_ed25519");
    NSPopUpButton *auth = nil;
    NSButton *save = buttonWithTitle(content, @"Save Connection");
    for (NSView *view in content.subviews) {
        if ([view isKindOfClass:NSPopUpButton.class] &&
            [((NSPopUpButton *)view).itemTitles containsObject:@"Password"])
            auth = (NSPopUpButton *)view;
        if ([view isKindOfClass:NSSecureTextField.class] &&
            NSEqualRects(view.frame, NSMakeRect(24, 210, 512, 24)))
            password = (NSSecureTextField *)view;
    }
    check(host && password && keyPath && auth && save,
          @"password authentication form controls exist");
    [auth selectItemWithTitle:@"Password"];
    [auth sendAction:auth.action to:auth.target];
    check(!password.hidden && keyPath.hidden,
          @"password auth displays only the password field");
    [auth selectItemWithTitle:@"SSH key"];
    [auth sendAction:auth.action to:auth.target];
    check(password.hidden && !keyPath.hidden,
          @"key auth displays only the key path field");
    [auth selectItemWithTitle:@"Password"];
    [auth sendAction:auth.action to:auth.target];
    host.stringValue = @"127.0.0.1";
    password.stringValue = @"test-only-password";
    __block Server *saved = nil;
    [sheet setValue:[^(Server *server) { saved = server; } copy] forKey:@"onSave"];
    [save performClick:nil];
    check(saved.usePassword && [saved passwordPlain].length > 0 &&
          [[saved passwordPlain] isEqualToString:@"test-only-password"],
          @"password auth saves and recovers the entered secret");
}

static void testMainWindowActions(AppDelegate *delegate, NSWindow *parent,
                                  NSInteger rdpPort, NSInteger vncPort) {
    NSView *content = parent.contentView;
    NSButton *refresh = buttonWithTitleInTree(content, @"Refresh");
    NSButton *remove = buttonWithTooltipInTree(content, @"Remove selected server");
    NSButton *connect = [delegate valueForKey:@"connectButton"];
    NSTableView *table = [delegate valueForKey:@"table"];
    NSSearchField *search = [delegate valueForKey:@"searchField"];
    NSSegmentedControl *tabs = [delegate valueForKey:@"detailTabs"];
    NSButton *closeTab = [delegate valueForKey:@"closeTerminalButton"];
    NSPopUpButton *interval = [delegate valueForKey:@"intervalPopup"];
    check(refresh && remove && connect && table && search && tabs && closeTab && interval,
          @"main window controls exist");
    [delegate selectServer:-1];
    check(!connect.enabled, @"Connect is disabled with no selection");

    [refresh performClick:nil];
    check(pumpUntil(25, ^BOOL {
        return [[delegate valueForKey:@"probing"] count] == 0;
    }), @"Refresh button completes all server probes");
    NSArray<Server *> *servers = [delegate valueForKey:@"servers"];
    NSDictionary<NSString *, ServerStats *> *stats = [delegate valueForKey:@"stats"];
    check(servers.count == 3, @"main list contains all saved protocols");
    for (Server *server in servers) {
        ServerStats *result = stats[server.uid];
        check(result.online, [NSString stringWithFormat:@"%@ refresh result is online (%@)",
                              server.protocol, result.err ?: @"no error detail"]);
    }

    NSMenu *viewMenu = submenuWithTitle(@"View");
    NSMenuItem *refreshNow = [viewMenu itemWithTitle:@"Refresh Now"];
    check(refreshNow != nil, @"View menu contains Refresh Now");
    refreshNow.target = delegate;
    NSUInteger handshakesBeforeMenuRefresh = gRDPHandshakeCount;
    [NSApp sendAction:refreshNow.action to:refreshNow.target from:refreshNow];
    check(pumpUntil(25, ^BOOL {
        return [[delegate valueForKey:@"probing"] count] == 0 &&
            gRDPHandshakeCount > handshakesBeforeMenuRefresh;
    }), @"Refresh Now menu command probes the servers");

    NSMenu *appMenu = submenuWithTitle(@"Server Box Lite");
    NSMenuItem *about = [appMenu itemWithTitle:@"About Server Box Lite"];
    check(about != nil, @"application menu contains About");
    about.target = delegate;
    [NSApp sendAction:about.action to:about.target from:about];
    check([gLastAlertMessage isEqualToString:@"Server Box Lite"],
          @"About menu command displays version information");

    search.stringValue = @"Edited VNC";
    [search sendAction:search.action to:search.target];
    check(table.numberOfRows == 1, @"connection search filters the server list");
    search.stringValue = @"no-such-server";
    [search sendAction:search.action to:search.target];
    check(table.numberOfRows == 0, @"connection search handles no matches");
    search.stringValue = @"";
    [search sendAction:search.action to:search.target];
    check(table.numberOfRows == 3, @"clearing search restores the server list");

    gAlertResponse = NSAlertSecondButtonReturn;
    gLastAlertMessage = nil;
    NSInteger vncIndex = indexOfProtocol(servers, @"VNC");
    check(vncIndex != NSNotFound, @"VNC server remains selectable");
    [delegate selectServer:vncIndex];
    check(connect.enabled && [connect.title isEqualToString:@"Connect VNC"],
          @"selection enables Connect with the matching protocol");

    NSInteger rdpIndex = indexOfProtocol(servers, @"RDP");
    check(rdpIndex != NSNotFound, @"RDP server remains selectable");
    [delegate selectServer:rdpIndex];
    gMockClientAvailable = NO;
    [connect performClick:nil];
    check([gLastAlertMessage isEqualToString:@"RDP client not found"],
          @"RDP Connect reports a missing client");
    gMockClientAvailable = YES;
    gOpenedURL = nil;
    [connect performClick:nil];
    NSString *expectedRDPAddress = [NSString stringWithFormat:
        @"full%%20address=s%%3A127.0.0.1%%3A%ld", (long)rdpPort];
    check(gOpenedURL && [gOpenedURL.absoluteString containsString:expectedRDPAddress],
          @"RDP Connect opens the expected remote address");
    NSView *termView = [delegate valueForKey:@"termView"];
    check(tabs.segmentCount == 1 && tabs.selectedSegment == 0 && termView.isHidden,
          @"non-SSH connections do not create terminal tabs");

    vncIndex = indexOfProtocol(servers, @"VNC");
    Server *vncServer = servers[vncIndex];
    [delegate selectServer:vncIndex];
    gMockClientAvailable = NO;
    [connect performClick:nil];
    check([gLastAlertMessage isEqualToString:@"VNC client not found"],
          @"VNC Connect reports a missing client");
    gMockClientAvailable = YES;
    gOpenedURL = nil;
    [connect performClick:nil];
    check([gOpenedURL.absoluteString isEqualToString:
           [NSString stringWithFormat:@"vnc://127.0.0.1:%ld", (long)vncPort]],
          @"VNC Connect opens the expected remote address");
    vncServer.host = @"2001:db8::1";
    gOpenedURL = nil;
    [connect performClick:nil];
    check([gOpenedURL.absoluteString isEqualToString:
           [NSString stringWithFormat:@"vnc://[2001:db8::1]:%ld", (long)vncPort]],
          @"VNC Connect brackets IPv6 hosts");
    vncServer.host = @"127.0.0.1";

    NSInteger sshIndex = indexOfProtocol(servers, @"SSH");
    check(sshIndex != NSNotFound, @"SSH server remains selectable");
    [delegate selectServer:sshIndex];
    check(connect.enabled && [connect.title isEqualToString:@"Open Terminal"],
          @"SSH selection enables Open Terminal");
    [connect performClick:nil];
    termView = [delegate valueForKey:@"termView"];
    NSView *statsView = [delegate valueForKey:@"statsView"];
    check(tabs.segmentCount == 2 && tabs.selectedSegment == 1 &&
          !termView.isHidden && statsView.isHidden,
          @"Open Terminal creates and selects a connection tab");
    Server *sshServer = servers[sshIndex];
    NSDictionary<NSString *, TerminalSession *> *sessions = [delegate valueForKey:@"sessions"];
    TerminalSession *session = sessions[sshServer.uid];
    check(session && session.isRunning, @"Open Terminal starts a live localhost SSH session");
    [connect performClick:nil];
    check(tabs.segmentCount == 2 && sessions[sshServer.uid] == session,
          @"opening the same connection reuses its existing terminal tab");
    pumpMainRunLoop(0.5);
    [session writeString:@"printf 'SBL_TERMINAL_OK\\n'\n"];
    check(pumpUntil(10, ^BOOL {
        return [session.screen.attributedString.string containsString:@"SBL_TERMINAL_OK"];
    }), @"terminal receives command output over SSH");

    NSUInteger savedCount = servers.count;
    NSUInteger saveCalls = gSaveCalls;
    AddSheetController *temporarySheet = beginAddSheet(delegate);
    NSView *temporaryContent = temporarySheet.window.contentView;
    NSTextField *temporaryHost = fieldWithPlaceholder(temporaryContent, @"server.example.com");
    NSTextField *temporaryUser = fieldWithPlaceholder(temporaryContent, @"root");
    NSTextField *temporaryKey = fieldWithPlaceholder(temporaryContent, @"~/.ssh/id_ed25519");
    NSPopUpButton *temporaryAuth = nil;
    for (NSView *view in temporaryContent.subviews) {
        if ([view isKindOfClass:NSPopUpButton.class] &&
            [((NSPopUpButton *)view).itemTitles containsObject:@"SSH key"])
            temporaryAuth = (NSPopUpButton *)view;
    }
    NSButton *openTerminal = buttonWithTitle(temporaryContent, @"Open Terminal");
    check(temporaryHost && temporaryUser && temporaryKey && temporaryAuth &&
          openTerminal && !openTerminal.hidden,
          @"SSH form offers an interactive terminal action");
    [temporaryAuth selectItemWithTitle:@"SSH key"];
    [temporaryAuth sendAction:temporaryAuth.action to:temporaryAuth.target];
    temporaryHost.stringValue = @"127.0.0.1";
    temporaryUser.stringValue = NSProcessInfo.processInfo.environment[@"SBL_TEST_SSH_USER"]
        ?: NSUserName();
    temporaryKey.stringValue = configuredSSHKeyPath();
    [openTerminal performClick:nil];
    check(pumpUntil(2, ^BOOL { return [delegate valueForKey:@"connectionSheet"] == nil; }),
          @"opening a terminal dismisses the connection sheet");
    check([[delegate valueForKey:@"servers"] count] == savedCount && gSaveCalls == saveCalls,
          @"opening a terminal does not save the connection or credentials");

    NSString *temporaryUID = [delegate valueForKey:@"activeTerminalUID"];
    TermTextView *textView = (TermTextView *)((TerminalView *)termView).documentView;
    TerminalSession *temporarySession = textView.session;
    check(tabs.segmentCount == 3 && tabs.selectedSegment == 2 &&
          temporarySession && temporarySession.isRunning && temporarySession != session,
          @"multiple SSH connections keep separate live terminal tabs");
    [temporarySession writeString:@"printf 'SBL_SECOND_TERMINAL_OK\\n'\n"];
    check(pumpUntil(10, ^BOOL {
        return [temporarySession.screen.attributedString.string
            containsString:@"SBL_SECOND_TERMINAL_OK"];
    }), @"second terminal tab receives interactive SSH output");

    [delegate selectServer:sshIndex];
    check(tabs.selectedSegment == 1 && sessions[sshServer.uid] == session,
          @"selecting another connection switches to its existing terminal tab");
    [tabs setSelectedSegment:2];
    [tabs sendAction:tabs.action to:tabs.target];
    [closeTab performClick:nil];
    check(!temporarySession.isRunning && tabs.segmentCount == 2 &&
          sessions[temporaryUID] == nil,
          @"closing a terminal tab disconnects only that session");
    [tabs setSelectedSegment:1];
    [tabs sendAction:tabs.action to:tabs.target];
    [closeTab performClick:nil];
    check(!session.isRunning && tabs.segmentCount == 1,
          @"closing the remaining terminal tab returns to Overview");

    for (NSInteger i = 0; i < 5; i++) {
        [interval selectItemAtIndex:i];
        [interval sendAction:interval.action to:interval.target];
        NSTimer *timer = [delegate valueForKey:@"timer"];
        NSTimeInterval expected[] = {0, 5, 10, 30, 60};
        check(i == 0 ? timer == nil
                     : timer && timer.isValid &&
                       fabs(timer.timeInterval - expected[i]) < 0.1,
              [NSString stringWithFormat:@"Auto-refresh option %@ applies",
               interval.titleOfSelectedItem]);
    }
    [interval selectItemAtIndex:0];
    [interval sendAction:interval.action to:interval.target];

    [delegate selectServer:-1];
    check(!connect.enabled, @"Connect disables after clearing selection");
    gLastAlertMessage = nil;
    [remove performClick:nil];
    check(gLastAlertMessage == nil &&
          [[delegate valueForKey:@"servers"] count] == 3,
          @"Remove button is harmless without a selection");
    [delegate selectServer:vncIndex];
    [remove performClick:nil];
    check([delegate valueForKey:@"connectionSheet"] == nil &&
          [[delegate valueForKey:@"servers"] count] == 3,
          @"Remove confirmation can be canceled");
    gAlertResponse = NSAlertFirstButtonReturn;
    [remove performClick:nil];
    check([[delegate valueForKey:@"servers"] count] == 2 && gSaveCalls == 5,
          @"Remove button deletes and persists the selected connection");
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

static void checkRejectedProbe(NSString *protocol, NSInteger port, NSString *message) {
    Server *server = [[Server alloc] init];
    server.protocol = protocol;
    server.host = @"127.0.0.1";
    server.port = port;
    __block ServerStats *stats = nil;
    [Probe probeServer:server done:^(ServerStats *result) { stats = result; }];
    check(pumpUntil(10, ^BOOL { return stats != nil; }) && !stats.online, message);
}

static void probeThreePerProtocol(NSInteger sshPort, NSInteger rdpPort, NSInteger vncPort) {
    NSArray<NSString *> *protocols = @[@"SSH", @"RDP", @"VNC"];
    NSInteger ports[] = {sshPort, rdpPort, vncPort};
    __block NSUInteger completed = 0;
    __block NSUInteger succeeded = 0;

    for (NSUInteger protocolIndex = 0; protocolIndex < protocols.count; protocolIndex++) {
        for (NSUInteger connectionIndex = 0; connectionIndex < 5; connectionIndex++) {
            Server *server = [[Server alloc] init];
            server.name = [NSString stringWithFormat:@"%@ live %lu",
                           protocols[protocolIndex], (unsigned long)connectionIndex + 1];
            server.protocol = protocols[protocolIndex];
            server.host = @"127.0.0.1";
            server.port = ports[protocolIndex];
            if ([server.protocol isEqualToString:@"SSH"]) {
                server.user = NSProcessInfo.processInfo.environment[@"SBL_TEST_SSH_USER"]
                    ?: NSUserName();
                server.usePassword = NO;
                server.keyPath = configuredSSHKeyPath();
            }
            [Probe probeServer:server done:^(ServerStats *stats) {
                if (stats.online) succeeded++;
                completed++;
            }];
        }
    }

    check(pumpUntil(60, ^BOOL { return completed == 15; }),
          @"15 concurrent protocol probes complete");
    check(succeeded == 15, [NSString stringWithFormat:
          @"five concurrent SSH, RDP negotiation, and VNC RFB probes succeed (%lu/15)",
          (unsigned long)succeeded]);
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

        gKnownHostsPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"sbl-known-hosts-%d", getpid()]];
        unlink(gKnownHostsPath.fileSystemRepresentation);
        Method loadMethod = class_getInstanceMethod(Store.class, @selector(loadServers));
        Method saveMethod = class_getInstanceMethod(Store.class, @selector(saveServers:));
        Method hostsMethod = class_getInstanceMethod(Store.class, @selector(knownHostsPath));
        Method alertMethod = class_getInstanceMethod(NSAlert.class, @selector(runModal));
        Method handlersMethod = class_getInstanceMethod(NSWorkspace.class,
            @selector(URLsForApplicationsToOpenURL:));
        Method openURLMethod = class_getInstanceMethod(NSWorkspace.class, @selector(openURL:));
        check(loadMethod && saveMethod && hostsMethod && alertMethod &&
              handlersMethod && openURLMethod, @"application test hooks found");
        method_setImplementation(loadMethod, (IMP)testLoadServers);
        method_setImplementation(saveMethod, (IMP)captureServerSave);
        method_setImplementation(hostsMethod, (IMP)testKnownHostsPath);
        method_setImplementation(alertMethod, (IMP)testAlertRunModal);
        method_setImplementation(handlersMethod, (IMP)testApplicationHandlers);
        method_setImplementation(openURLMethod, (IMP)testOpenURL);
        AppDelegate *delegate = [[AppDelegate alloc] init];
        [delegate applicationDidFinishLaunching:nil];
        NSWindow *parent = [delegate valueForKey:@"window"];
        check(parent != nil &&
              buttonWithTooltipInTree(parent.contentView, @"Add server") != nil,
              @"application startup builds its main window");
        check(parent.frame.size.width >= 1280,
              @"application starts with a wider terminal workspace");
        check(buttonWithTooltipInTree(parent.contentView, @"Remove selected server") != nil &&
              buttonWithTitleInTree(parent.contentView, @"Refresh") != nil,
              @"application startup wires the main action buttons");
        NSPopUpButton *startupInterval = [delegate valueForKey:@"intervalPopup"];
        NSTimer *startupTimer = [delegate valueForKey:@"timer"];
        check(startupInterval.indexOfSelectedItem == 2 && startupTimer.isValid &&
              fabs(startupTimer.timeInterval - 10) < 0.1,
              @"application startup enables the default 10-second refresh");
        [startupInterval selectItemAtIndex:0];
        [startupInterval sendAction:startupInterval.action to:startupInterval.target];
        testPasswordAuthForm();
        testTerminalKeyEvents();

        BOOL liveLab = [NSProcessInfo.processInfo.environment[@"SBL_TEST_LAB"]
                        isEqualToString:@"1"];
        MockService rdpService = {0}, vncService = {0}, wrongService = {0};
        NSInteger sshPort = configuredPort(@"SBL_TEST_SSH_PORT", 22);
        NSInteger rdpPort = configuredPort(@"SBL_TEST_RDP_PORT", 0);
        NSInteger vncPort = configuredPort(@"SBL_TEST_VNC_PORT", 0);
        if (liveLab) {
            check(sshPort > 0 && rdpPort > 0 && vncPort > 0,
                  @"live lab ports are configured");
        } else {
            rdpPort = startMockService(&rdpService, YES, NO);
            vncPort = startMockService(&vncService, NO, YES);
        }
        configureAndSave(delegate, parent, @"SSH", sshPort);
        configureAndSave(delegate, parent, @"RDP", rdpPort);
        configureAndSave(delegate, parent, @"VNC", vncPort);
        check(gSaveCalls == 3, @"each protocol persists once");
        if (!liveLab) {
            check(pumpUntil(2, ^BOOL { return gRDPHandshakeCount >= 1; }),
                  @"RDP test sends and validates negotiation bytes");
            NSInteger wrongPort = startMockService(&wrongService, NO, NO);
            checkRejectedProbe(@"RDP", wrongPort, @"RDP rejects a generic TCP listener");
            checkRejectedProbe(@"VNC", wrongPort, @"VNC rejects a non-RFB listener");
            stopMockService(&wrongService);
        }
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

        testMainWindowActions(delegate, parent, rdpPort, vncPort);

        __block ServerStats *networkStats = nil;
        Server *localSSH = [[delegate valueForKey:@"servers"] firstObject];
        [Probe probeServer:localSSH done:^(ServerStats *stats) { networkStats = stats; }];
        check(pumpUntil(25, ^BOOL { return networkStats != nil; }),
              @"SSH network-rate probe completes");
        check(networkStats.online && networkStats.networkRateAvailable,
              @"SSH probe reports aggregate network rates");
        printf("Network sample: RX %s/s, TX %s/s\n",
               SBFormatBytes(networkStats.networkRxBytesPerSecond).UTF8String,
               SBFormatBytes(networkStats.networkTxBytesPerSecond).UTF8String);
        probeThreePerProtocol(sshPort, rdpPort, vncPort);

        pumpMainRunLoop(2.0);
        check(gSaveCalls == 5, @"stress run has no duplicate persistence");
        if (!liveLab) {
            stopMockService(&rdpService);
            stopMockService(&vncService);
        }
        unlink(gKnownHostsPath.fileSystemRepresentation);
        [parent close];
        printf("CONNECTION_FLOW_STRESS_OK\n");
        fflush(stdout);
        _exit(0);
    }
    return 1;
}
