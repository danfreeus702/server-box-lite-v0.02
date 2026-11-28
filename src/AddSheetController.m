#import "AddSheetController.h"
#import "Probe.h"

@interface AddSheetController () <NSTextFieldDelegate>
@property (strong) NSTextField *nameField, *hostField, *portField, *userField;
@property (strong) NSTextField *keyPathField, *resultLabel;
@property (strong) NSSecureTextField *passwordField, *passphraseField;
@property (strong) NSPopUpButton *authPopup, *protocolPopup;
@property (strong) NSButton *saveButton, *testButton;
@property (strong) Server *editing;
@property (copy) void (^onSave)(Server *);
@property (copy) void (^onCancel)(void);
@end

@implementation AddSheetController

- (instancetype)initWithServer:(Server *)existing {
    NSRect r = NSMakeRect(0, 0, 430, 360);
    NSWindow *w = [[NSWindow alloc] initWithContentRect:r
                                              styleMask:NSWindowStyleMaskTitled
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    w.title = existing ? @"Edit Server" : @"Add Server";
    if (self = [super initWithWindow:w]) {
        _editing = existing;
        [self buildUI];
        if (existing) [self fillFrom:existing];
    }
    return self;
}

- (void)buildUI {
    NSView *c = self.window.contentView;
    CGFloat x = 110, y = 315, w = 290, labW = 100;

    void (^label)(NSString *, CGFloat) = ^(NSString *s, CGFloat yy) {
        NSTextField *l = [NSTextField labelWithString:s];
        l.frame = NSMakeRect(18, yy + 3, labW, 20);
        l.alignment = NSTextAlignmentRight;
        [c addSubview:l];
    };

    label(@"Name", y);
    _nameField = [NSTextField textFieldWithString:@""];
    _nameField.frame = NSMakeRect(x, y, w, 22);
    _nameField.placeholderString = @"My Server";
    [c addSubview:_nameField];

    y -= 32; label(@"Host", y);
    _hostField = [NSTextField textFieldWithString:@""];
    _hostField.frame = NSMakeRect(x, y, w, 22);
    _hostField.placeholderString = @"example.com or 192.168.1.10";
    [c addSubview:_hostField];

    y -= 32; label(@"Port", y);
    _portField = [NSTextField textFieldWithString:@"22"];
    _portField.frame = NSMakeRect(x, y, 70, 22);
    [c addSubview:_portField];

    label(@"User", y);
    _userField = [NSTextField textFieldWithString:@""];
    _userField.frame = NSMakeRect(x + 85, y, w - 85, 22);
    _userField.placeholderString = @"root";
    [c addSubview:_userField];

    y -= 32; label(@"Protocol", y);
    _protocolPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x, y, 140, 24) pullsDown:NO];
    [_protocolPopup addItemsWithTitles:@[@"SSH", @"RDP", @"VNC"]];
    [_protocolPopup setTarget:self];
    [_protocolPopup setAction:@selector(protocolChanged:)];
    [c addSubview:_protocolPopup];

    y -= 32; label(@"Auth", y);
    _authPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x, y, 140, 24) pullsDown:NO];
    [_authPopup addItemsWithTitles:@[@"Password", @"SSH key"]];
    [_authPopup setTarget:self];
    [_authPopup setAction:@selector(authChanged:)];
    [c addSubview:_authPopup];

    y -= 32; label(@"Password", y);
    _passwordField = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(x, y, w, 22)];
    [c addSubview:_passwordField];

    label(@"Key path", y);
    _keyPathField = [NSTextField textFieldWithString:@""];
    _keyPathField.frame = NSMakeRect(x, y, w, 22);
    _keyPathField.placeholderString = @"~/.ssh/id_ed25519";
    [c addSubview:_keyPathField];

    y -= 32; label(@"Key passphrase", y);
    _passphraseField = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(x, y, w, 22)];
    _passphraseField.placeholderString = @"(optional)";
    [c addSubview:_passphraseField];

    y -= 44;
    _testButton = [NSButton buttonWithTitle:@"Test Connection" target:self action:@selector(test:)];
    _testButton.frame = NSMakeRect(x, y, 140, 28);
    [c addSubview:_testButton];

    _resultLabel = [NSTextField wrappingLabelWithString:@""];
    _resultLabel.frame = NSMakeRect(x + 150, y - 4, w - 150 + 20, 36);
    _resultLabel.font = [NSFont systemFontOfSize:11.5];
    _resultLabel.textColor = NSColor.secondaryLabelColor;
    [c addSubview:_resultLabel];

    y -= 42;
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancel:)];
    cancel.frame = NSMakeRect(430 - 185, y, 82, 30);
    cancel.keyEquivalent = @"\e";
    [c addSubview:cancel];

    _saveButton = [NSButton buttonWithTitle:@"Save" target:self action:@selector(save:)];
    _saveButton.frame = NSMakeRect(430 - 95, y, 82, 30);
    _saveButton.keyEquivalent = @"\r";
    _saveButton.bezelColor = NSColor.controlAccentColor;
    [c addSubview:_saveButton];
    [self protocolChanged:nil];
}

- (void)fillFrom:(Server *)s {
    _nameField.stringValue = s.name ?: @"";
    _hostField.stringValue = s.host ?: @"";
    _portField.stringValue = [NSString stringWithFormat:@"%ld", (long)(s.port ?: 22)];
    _userField.stringValue = s.user ?: @"root";
    [_protocolPopup selectItemWithTitle:s.protocol ?: @"SSH"];
    [self protocolChanged:nil];
    [_authPopup selectItemAtIndex:s.usePassword ? 0 : 1];
    _passwordField.stringValue = [s passwordPlain] ?: @"";
    _keyPathField.stringValue = s.keyPath ?: @"";
    _passphraseField.stringValue = [s passphrasePlain] ?: @"";
    [self authChanged:nil];
}

- (void)protocolChanged:(id)sender {
    NSInteger protocolIndex = _protocolPopup.indexOfSelectedItem;
    BOOL ssh = protocolIndex == 0;
    NSInteger defaultPort = ssh ? 22 : (protocolIndex == 1 ? 3389 : 5900);
    NSInteger currentPort = _portField.stringValue.integerValue;
    if (currentPort == 22 || currentPort == 3389 || currentPort == 5900)
        _portField.stringValue = [NSString stringWithFormat:@"%ld", (long)defaultPort];

    for (NSView *v in self.window.contentView.subviews) {
        if ([v isKindOfClass:NSTextField.class]) {
            NSString *text = [(NSTextField *)v stringValue];
            if ([text isEqualToString:@"Auth"]) v.hidden = !ssh;
            if ([text isEqualToString:@"Password"]) v.hidden = !ssh || _authPopup.indexOfSelectedItem != 0;
            if ([text isEqualToString:@"Key path"]) v.hidden = !ssh || _authPopup.indexOfSelectedItem == 0;
            if ([text isEqualToString:@"Key passphrase"]) v.hidden = !ssh || _authPopup.indexOfSelectedItem == 0;
            if ([text isEqualToString:@"User"]) v.hidden = protocolIndex == 2;
        }
    }
    _userField.hidden = protocolIndex == 2;
    [self authChanged:nil];
}

- (void)authChanged:(id)sender {
    BOOL ssh = (_protocolPopup.indexOfSelectedItem == 0);
    BOOL pw = (_authPopup.indexOfSelectedItem == 0);
    _authPopup.hidden = !ssh;
    _passwordField.hidden = !ssh || !pw;
    _keyPathField.hidden = !ssh || pw;
    _passphraseField.hidden = !ssh || pw;
    // label swap: hide the inactive label by walking siblings is fussy; simplest: repurpose labels
    // find labels: they were added in order; we set them hidden via tags
    for (NSView *v in self.window.contentView.subviews) {
        if ([v isKindOfClass:NSTextField.class] && v != _nameField && v != _hostField &&
            v != _portField && v != _userField && v != _keyPathField && v != _resultLabel) {
            // this is one of the right-aligned labels
            NSString *t = [(NSTextField *)v stringValue];
            if ([t isEqualToString:@"Auth"]) v.hidden = !ssh;
            if ([t isEqualToString:@"Password"]) v.hidden = !ssh || !pw;
            if ([t isEqualToString:@"Key path"]) v.hidden = !ssh || pw;
            if ([t isEqualToString:@"Key passphrase"]) v.hidden = !ssh || pw;
            if ([t isEqualToString:@"User"]) v.hidden = _protocolPopup.indexOfSelectedItem == 2;
        }
    }
}

- (Server *)collectServer {
    NSString *host = [_hostField.stringValue stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceCharacterSet]];
    if (!host.length) {
        _resultLabel.textColor = NSColor.systemRedColor;
        _resultLabel.stringValue = @"Host is required.";
        return nil;
    }
    NSInteger port = _portField.stringValue.integerValue;
    NSInteger protocolIndex = _protocolPopup.indexOfSelectedItem;
    BOOL ssh = protocolIndex == 0;
    if (port <= 0 || port > 65535) port = ssh ? 22 : (protocolIndex == 1 ? 3389 : 5900);

    Server *s = _editing ?: [[Server alloc] init];
    s.protocol = ssh ? @"SSH" : (protocolIndex == 1 ? @"RDP" : @"VNC");
    s.name = _nameField.stringValue.length ? _nameField.stringValue : host;
    s.host = host;
    s.port = port;
    s.user = protocolIndex == 2 ? @"" : (_userField.stringValue.length ? _userField.stringValue : @"root");
    s.usePassword = ssh && (_authPopup.indexOfSelectedItem == 0);
    s.keyPath = _keyPathField.stringValue ?: @"";
    if (!ssh) {
        [s setPasswordPlain:@""];
        [s setPassphrasePlain:@""];
        s.keyPath = @"";
    } else {
        // Only overwrite stored secrets when the user typed something (allows keeping old value in edit mode)
        if (_passwordField.stringValue.length || s.usePassword) [s setPasswordPlain:_passwordField.stringValue];
        if (_passphraseField.stringValue.length || !s.usePassword) [s setPassphrasePlain:_passphraseField.stringValue];
        if (!s.usePassword) [s setPasswordPlain:@""];
        if (s.usePassword) [s setPassphrasePlain:@""];
    }
    return s;
}

- (void)test:(id)sender {
    Server *s = [self collectServer];
    if (!s) return;
    _testButton.enabled = NO;
    _resultLabel.textColor = NSColor.secondaryLabelColor;
    _resultLabel.stringValue = @"Testing…";
    __weak typeof(self) wself = self;
    [Probe testServer:s done:^(ServerStats *st) {
        __strong typeof(wself) slf = wself;
        if (!slf) return;
        slf.testButton.enabled = YES;
        if (st.online) {
            slf.resultLabel.textColor = NSColor.systemGreenColor;
            slf.resultLabel.stringValue = [NSString stringWithFormat:@"OK — %@%@",
                                           st.osLabel ?: @"connected",
                                           st.memTotal ? [NSString stringWithFormat:@" · %@ RAM",
                                                          SBFormatBytes(st.memTotal)] : @""];
        } else {
            slf.resultLabel.textColor = NSColor.systemRedColor;
            slf.resultLabel.stringValue = st.err ?: @"failed";
        }
    }];
}

- (void)save:(id)sender {
    Server *s = [self collectServer];
    if (!s) return;
    void (^cb)(Server *) = _onSave;
    [self.window.sheetParent endSheet:self.window];
    if (cb) cb(s);
}

- (void)cancel:(id)sender {
    void (^cb)(void) = _onCancel;
    [self.window.sheetParent endSheet:self.window];
    if (cb) cb();
}

- (void)beginSheetInWindow:(NSWindow *)window
                    onSave:(void (^)(Server *srv))onSave
                  onCancel:(void (^)(void))onCancel {
    _onSave = onSave;
    _onCancel = onCancel;
    [window beginSheet:self.window completionHandler:nil];
}

@end
