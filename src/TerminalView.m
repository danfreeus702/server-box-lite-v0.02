#import "TerminalView.h"
#import "Store.h"

#import <util.h>       // forkpty
#include <termios.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <signal.h>

static const NSInteger kTermCols = 135;
static const NSInteger kTermRows = 34;

#pragma mark - TerminalSession

@implementation TerminalSession {
    int _master;
    pid_t _pid;
    dispatch_source_t _readSrc;
    BOOL _running;
}

- (instancetype)initWithServer:(Server *)srv {
    if (self = [super init]) {
        _screen = [[VTScreen alloc] initWithCols:kTermCols rows:kTermRows];
        _master = -1;
        _pid = -1;
        [self spawnForServer:srv];
    }
    return self;
}

- (void)spawnForServer:(Server *)srv {
    NSString *kh = [[Store shared] knownHostsPath];

    NSMutableArray *args = [NSMutableArray array];
    [args addObjectsFromArray:@[
        @"-tt",
        @"-o", @"ConnectTimeout=10",
        @"-o", @"ServerAliveInterval=15",
        @"-o", @"StrictHostKeyChecking=accept-new",
        [NSString stringWithFormat:@"-oUserKnownHostsFile=%@", kh],
        @"-o", @"LogLevel=ERROR",
        @"-p", [NSString stringWithFormat:@"%ld", (long)srv.port],
    ]];

    NSString *secret = nil;
    NSString *askpass = [[NSBundle mainBundle] pathForResource:@"askpass" ofType:@"sh"];
    if (srv.usePassword) {
        secret = [srv passwordPlain];
        [args addObjectsFromArray:@[@"-o", @"PreferredAuthentications=password,keyboard-interactive"]];
    } else {
        if (srv.keyPath.length) [args addObjectsFromArray:@[@"-i", srv.keyPath, @"-o", @"IdentitiesOnly=yes"]];
        [args addObjectsFromArray:@[@"-o", @"PreferredAuthentications=publickey"]];
        if ([srv passphrasePlain].length && askpass) secret = [srv passphrasePlain];
        else [args addObjectsFromArray:@[@"-o", @"BatchMode=yes"]];
    }
    [args addObject:[NSString stringWithFormat:@"%@@%@", srv.user, srv.host]];

    struct winsize ws = { .ws_row = (unsigned short)kTermRows,
                          .ws_col = (unsigned short)kTermCols };
    int master = -1;
    pid_t pid = forkpty(&master, NULL, NULL, &ws);
    if (pid < 0) {
        [self.screen feed:[@"forkpty failed (cannot allocate a pseudo-terminal)\n"
                           dataUsingEncoding:NSUTF8StringEncoding]];
        if (self.onEnded) dispatch_async(dispatch_get_main_queue(), ^{ self.onEnded(@"forkpty failed"); });
        return;
    }
    if (pid == 0) {
        // child
        NSMutableArray *cargs = [NSMutableArray array];
        [cargs addObject:@"/usr/bin/ssh"];
        for (NSString *a in args) [cargs addObject:a];
        char **argv = malloc(sizeof(char *) * (cargs.count + 1));
        for (NSUInteger i = 0; i < cargs.count; i++)
            argv[i] = (char *)[cargs[i] UTF8String];
        argv[cargs.count] = NULL;

        // env: parent env + optional askpass
        extern char **environ;
        NSMutableArray *envList = [NSMutableArray array];
        char **e = environ;
        for (; e && *e; e++) [envList addObject:[NSString stringWithUTF8String:*e]];
        if (secret && askpass) {
            [envList addObject:[NSString stringWithFormat:@"SSH_ASKPASS=%@", askpass]];
            [envList addObject:@"SSH_ASKPASS_REQUIRE=force"];
            [envList addObject:[NSString stringWithFormat:@"SB_PASS=%@", secret]];
            [envList addObject:@"DISPLAY=none"];
        }
        char **envp = malloc(sizeof(char *) * (envList.count + 1));
        for (NSUInteger i = 0; i < envList.count; i++)
            envp[i] = (char *)[envList[i] UTF8String];
        envp[envList.count] = NULL;

        execve("/usr/bin/ssh", argv, envp);
        _exit(127);
    }

    _pid = pid;
    _master = master;
    _running = YES;

    dispatch_queue_t q = dispatch_queue_create("sbl.term.read", DISPATCH_QUEUE_SERIAL);
    _readSrc = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, master, 0, q);
    __weak typeof(self) wself = self;
    dispatch_source_set_event_handler(_readSrc, ^{
        __strong typeof(wself) s = wself;
        if (!s) return;
        unsigned char buf[4096];
        ssize_t n = read(master, buf, sizeof(buf));
        if (n <= 0) {
            [s ptyEnded:@"session ended"];
            return;
        }
        NSData *d = [NSData dataWithBytes:buf length:(NSUInteger)n];
        [s->_screen feed:d];
        if (s.onOutput) dispatch_async(dispatch_get_main_queue(), s.onOutput);
    });
    dispatch_source_set_cancel_handler(_readSrc, ^{
        close(master);
    });
    dispatch_resume(_readSrc);
}

- (void)ptyEnded:(NSString *)reason {
    if (!_running) return;
    _running = NO;
    if (_readSrc) { dispatch_source_cancel(_readSrc); _readSrc = nil; }
    void (^cb)(NSString *) = self.onEnded;
    if (cb) dispatch_async(dispatch_get_main_queue(), ^{ cb(reason); });
}

- (BOOL)isRunning { return _running; }

- (void)writeString:(NSString *)s {
    if (!_running || _master < 0) return;
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    write(_master, d.bytes, d.length);
}

- (void)shutdown {
    _running = NO;
    if (_readSrc) { dispatch_source_cancel(_readSrc); _readSrc = nil; }
    if (_pid > 0) {
        kill(_pid, SIGHUP);
    }
    if (_master >= 0) {
        int m = _master;
        _master = -1;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            close(m);
        });
    }
}

- (void)dealloc {
    [self shutdown];
}

@end

#pragma mark - TermTextView

@implementation TermTextView

- (void)keyDown:(NSEvent *)ev {
    TerminalSession *s = self.session;
    if (!s || !s.isRunning) { [super keyDown:ev]; return; }

    NSEventModifierFlags f = ev.modifierFlags;

    if (f & NSEventModifierFlagCommand) {
        // Cmd+C: copy selection; otherwise send ^C
        if ([[ev characters] isEqualToString:@"c"] && self.selectedRange.length > 0) {
            [self copy:nil];
            return;
        }
        if ([[ev characters] isEqualToString:@"v"]) {
            NSString *pb = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
            if (pb) [s writeString:pb];
            return;
        }
        [super keyDown:ev];
        return;
    }

    unichar uk = [[ev charactersIgnoringModifiers] characterAtIndex:0];
    if (f & NSEventModifierFlagControl && uk >= 'a' && uk <= 'z') {
        unichar cc = (unichar)(uk - 'a' + 1);
        [s writeString:[NSString stringWithFormat:@"%C", cc]];
        return;
    }

    switch (ev.keyCode) {
        case 36: case 76: [s writeString:@"\r"]; return;      // return / enter
        case 48: [s writeString:@"\t"]; return;               // tab
        case 51: [s writeString:@"\x7f"]; return;             // delete (backspace)
        case 117: [s writeString:@"\x04"]; return;            // forward delete -> EOF char? send DEL-seq
        case 123: [s writeString:@"\x1b[D"]; return;          // left
        case 124: [s writeString:@"\x1b[C"]; return;          // right
        case 125: [s writeString:@"\x1b[A"]; return;          // up
        case 126: [s writeString:@"\x1b[B"]; return;          // down
        case 115: [s writeString:@"\x01"]; return;            // home -> ^A
        case 119: [s writeString:@"\x05"]; return;            // end -> ^E
        case 116: [s writeString:@"\x1b[5~"]; return;         // page up
        case 121: [s writeString:@"\x1b[6~"]; return;         // page down
        default: break;
    }

    NSString *chars = ev.characters;
    if (chars.length) {
        // Option-key composed characters come through ev.characters
        if (f & NSEventModifierFlagOption && chars.length == 1) {
            [s writeString:[NSString stringWithFormat:@"\x1b%C", [chars characterAtIndex:0]]];
            return;
        }
        [s writeString:chars];
    }
}

- (BOOL)becomeFirstResponder {
    BOOL ok = [super becomeFirstResponder];
    return ok;
}

@end

#pragma mark - TerminalView

@implementation TerminalView

- (instancetype)initWithFrame:(NSRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.hasVerticalScroller = YES;
        self.borderType = NSNoBorder;
        TermTextView *tv = [[TermTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        tv.editable = NO;
        tv.richText = NO;
        tv.automaticQuoteSubstitutionEnabled = NO;
        tv.automaticDashSubstitutionEnabled = NO;
        tv.automaticTextReplacementEnabled = NO;
        tv.automaticSpellingCorrectionEnabled = NO;
        tv.usesFindBar = NO;
        tv.drawsBackground = YES;
        tv.backgroundColor = [NSColor colorWithCalibratedRed:0.09 green:0.09 blue:0.11 alpha:1];
        tv.textContainerInset = NSMakeSize(6, 6);
        tv.font = [NSFont monospacedSystemFontOfSize:12.5 weight:NSFontWeightRegular];
        tv.textColor = [NSColor colorWithCalibratedRed:0.88 green:0.88 blue:0.90 alpha:1];
        tv.minSize = NSMakeSize(0, 0);
        tv.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
        tvVerticallyResizable(tv);
        self.documentView = tv;
    }
    return self;
}

static void tvVerticallyResizable(TermTextView *tv) {
    [tv setVerticallyResizable:YES];
    [tv setHorizontallyResizable:NO];
    [tv.textContainer setContainerSize:NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX)];
    [tv.textContainer setWidthTracksTextView:YES];
}

- (void)attachSession:(TerminalSession *)session {
    TermTextView *tv = (TermTextView *)self.documentView;
    tv.session = session;
    __weak typeof(self) wself = self;
    session.onOutput = ^{
        [wself refresh];
    };
    [self refresh];
}

- (void)refresh {
    TermTextView *tv = (TermTextView *)self.documentView;
    if (!tv.session) return;
    NSAttributedString *content = tv.session.screen.attributedString;
    if (!content.length) return;

    // Preserve scroll position if user scrolled up; otherwise follow the tail.
    BOOL atBottom = (NSMaxY(tv.visibleRect) >= NSMaxY(tv.bounds) - 2);

    NSTextStorage *ts = tv.textStorage;
    [ts beginEditing];
    [ts setAttributedString:content];
    [ts endEditing];

    if (atBottom) {
        NSRange r = NSMakeRange(ts.length, 0);
        [tv scrollRangeToVisible:r];
    }
}

@end
