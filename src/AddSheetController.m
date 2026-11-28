#import "AddSheetController.h"
#import "Probe.h"

@interface AddSheetController ()
@property (strong) NSTextField *nameField, *hostField, *portField, *userField;
@property (strong) NSTextField *nameLabel, *hostLabel, *portLabel, *userLabel;
@property (strong) NSTextField *protocolLabel, *authLabel, *passwordLabel;
@property (strong) NSTextField *keyPathLabel, *passphraseLabel;
@property (strong) NSTextField *keyPathField, *resultLabel, *connectionNote;
@property (strong) NSSecureTextField *passwordField, *passphraseField;
@property (strong) NSPopUpButton *authPopup, *protocolPopup;
@property (strong) NSButton *saveButton, *testButton, *openTerminalButton;
@property (strong) Server *editing;
@property (copy) void (^onSave)(Server *);
@property (copy) void (^onCancel)(void);
@end

@implementation AddSheetController

- (instancetype)initWithServer:(Server *)existing {
    NSRect frame = NSMakeRect(0, 0, 560, 610);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = existing ? @"Edit Connection" : @"New Connection";
    if (self = [super initWithWindow:window]) {
        _editing = existing;
        [self buildUI];
        if (existing) [self fillFrom:existing];
    }
    return self;
}

- (void)buildUI {
    NSView *content = self.window.contentView;
    CGFloat left = 24, fullWidth = 512;
    NSTextField *(^makeLabel)(NSString *, NSRect) = ^NSTextField *(NSString *text, NSRect frame) {
        NSTextField *label = [NSTextField labelWithString:text];
        label.frame = frame;
        label.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
        label.textColor = NSColor.secondaryLabelColor;
        [content addSubview:label];
        return label;
    };

    _nameLabel = makeLabel(@"Connection name", NSMakeRect(left, 565, fullWidth, 18));
    _nameField = [NSTextField textFieldWithString:@""];
    _nameField.frame = NSMakeRect(left, 535, fullWidth, 24);
    _nameField.placeholderString = @"For example, Production server";
    [content addSubview:_nameField];

    _hostLabel = makeLabel(@"Host name or IP address", NSMakeRect(left, 500, fullWidth, 18));
    _hostField = [NSTextField textFieldWithString:@""];
    _hostField.frame = NSMakeRect(left, 470, fullWidth, 24);
    _hostField.placeholderString = @"server.example.com";
    [content addSubview:_hostField];

    CGFloat portX = 376, portWidth = 160;
    _protocolLabel = makeLabel(@"Protocol", NSMakeRect(left, 435, 330, 18));
    _portLabel = makeLabel(@"Port", NSMakeRect(portX, 435, portWidth, 18));
    _protocolPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(left, 405, 330, 26) pullsDown:NO];
    [_protocolPopup addItemsWithTitles:@[@"SSH", @"RDP", @"VNC"]];
    _protocolPopup.target = self;
    _protocolPopup.action = @selector(protocolChanged:);
    [content addSubview:_protocolPopup];

    _portField = [NSTextField textFieldWithString:@"22"];
    _portField.frame = NSMakeRect(portX, 405, portWidth, 26);
    [content addSubview:_portField];

    _userLabel = makeLabel(@"Username", NSMakeRect(left, 370, fullWidth, 18));
    _userField = [NSTextField textFieldWithString:@""];
    _userField.frame = NSMakeRect(left, 340, fullWidth, 24);
    _userField.placeholderString = @"root";
    [content addSubview:_userField];

    _authLabel = makeLabel(@"SSH authentication", NSMakeRect(left, 305, fullWidth, 18));
    _authPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(left, 275, fullWidth, 26) pullsDown:NO];
    [_authPopup addItemsWithTitles:@[@"Password", @"SSH key"]];
    _authPopup.target = self;
    _authPopup.action = @selector(authChanged:);
    [content addSubview:_authPopup];

    _passwordLabel = makeLabel(@"Password", NSMakeRect(left, 240, fullWidth, 18));
    _passwordField = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(left, 210, fullWidth, 24)];
    [content addSubview:_passwordField];

    _keyPathLabel = makeLabel(@"SSH private key", NSMakeRect(left, 240, fullWidth, 18));
    _keyPathField = [NSTextField textFieldWithString:@""];
    _keyPathField.frame = NSMakeRect(left, 210, fullWidth, 24);
    _keyPathField.placeholderString = @"~/.ssh/id_ed25519";
    [content addSubview:_keyPathField];

    _passphraseLabel = makeLabel(@"Key passphrase (optional)", NSMakeRect(left, 175, fullWidth, 18));
    _passphraseField = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(left, 145, fullWidth, 24)];
    _passphraseField.placeholderString = @"Leave blank if the key has no passphrase";
    [content addSubview:_passphraseField];

    _connectionNote = [NSTextField wrappingLabelWithString:@""];
    _connectionNote.frame = NSMakeRect(left, 294, fullWidth, 36);
    _connectionNote.font = [NSFont systemFontOfSize:12];
    _connectionNote.textColor = NSColor.secondaryLabelColor;
    [content addSubview:_connectionNote];

    _testButton = [NSButton buttonWithTitle:@"Test Connection" target:self action:@selector(test:)];
    _testButton.frame = NSMakeRect(left, 78, 144, 28);
    [content addSubview:_testButton];

    _openTerminalButton = [NSButton buttonWithTitle:@"Open Terminal"
                                             target:self
                                             action:@selector(openTerminal:)];
    _openTerminalButton.frame = NSMakeRect(left, 20, 128, 30);
    [content addSubview:_openTerminalButton];

    _resultLabel = [NSTextField wrappingLabelWithString:@""];
    _resultLabel.frame = NSMakeRect(180, 72, 356, 40);
    _resultLabel.font = [NSFont systemFontOfSize:12];
    _resultLabel.textColor = NSColor.secondaryLabelColor;
    [content addSubview:_resultLabel];

    NSBox *separator = [[NSBox alloc] initWithFrame:NSMakeRect(left, 62, fullWidth, 1)];
    separator.boxType = NSBoxSeparator;
    [content addSubview:separator];

    NSButton *cancelButton = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancel:)];
    cancelButton.frame = NSMakeRect(332, 20, 78, 30);
    cancelButton.keyEquivalent = @"\e";
    [content addSubview:cancelButton];

    _saveButton = [NSButton buttonWithTitle:@"Save Connection" target:self action:@selector(save:)];
    _saveButton.frame = NSMakeRect(420, 20, 116, 30);
    _saveButton.keyEquivalent = @"\r";
    _saveButton.bezelColor = NSColor.controlAccentColor;
    [content addSubview:_saveButton];

    [self protocolChanged:nil];
}

- (void)fillFrom:(Server *)server {
    _nameField.stringValue = server.name ?: @"";
    _hostField.stringValue = server.host ?: @"";
    _userField.stringValue = server.user ?: @"";
    if ([_protocolPopup indexOfItemWithTitle:server.protocol] != -1)
        [_protocolPopup selectItemWithTitle:server.protocol];
    NSInteger defaultPort = _protocolPopup.indexOfSelectedItem == 1 ? 3389
        : (_protocolPopup.indexOfSelectedItem == 2 ? 5900 : 22);
    _portField.stringValue = [NSString stringWithFormat:@"%ld", (long)(server.port ?: defaultPort)];
    [self protocolChanged:nil];
    [_authPopup selectItemAtIndex:server.usePassword ? 0 : 1];
    _passwordField.stringValue = [server passwordPlain] ?: @"";
    _keyPathField.stringValue = server.keyPath ?: @"";
    _passphraseField.stringValue = [server passphrasePlain] ?: @"";
    [self authChanged:nil];
}

- (void)protocolChanged:(id)sender {
    NSInteger index = _protocolPopup.indexOfSelectedItem;
    BOOL ssh = index == 0;
    _openTerminalButton.hidden = !ssh;
    NSInteger defaultPort = ssh ? 22 : (index == 1 ? 3389 : 5900);
    NSInteger currentPort = _portField.stringValue.integerValue;
    if (currentPort == 22 || currentPort == 3389 || currentPort == 5900)
        _portField.stringValue = [NSString stringWithFormat:@"%ld", (long)defaultPort];

    _userLabel.hidden = index == 2;
    _userField.hidden = index == 2;
    _connectionNote.hidden = ssh;
    _connectionNote.stringValue = index == 1
        ? @"RDP authentication is handled by the remote desktop client."
        : @"VNC authentication is handled by your VNC viewer; Server Box Lite does not save its password.";
    [self authChanged:nil];
}

- (void)authChanged:(id)sender {
    BOOL ssh = _protocolPopup.indexOfSelectedItem == 0;
    BOOL password = _authPopup.indexOfSelectedItem == 0;
    _authLabel.hidden = !ssh;
    _authPopup.hidden = !ssh;
    _passwordLabel.hidden = !ssh || !password;
    _passwordField.hidden = !ssh || !password;
    _keyPathLabel.hidden = !ssh || password;
    _keyPathField.hidden = !ssh || password;
    _passphraseLabel.hidden = !ssh || password;
    _passphraseField.hidden = !ssh || password;
}

- (Server *)collectServer {
    NSString *host = [_hostField.stringValue stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!host.length) {
        _resultLabel.textColor = NSColor.systemRedColor;
        _resultLabel.stringValue = @"Enter a host name or IP address.";
        [self.window makeFirstResponder:_hostField];
        return nil;
    }

    NSString *portText = [_portField.stringValue stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    NSInteger port = portText.integerValue;
    if (!portText.length || [portText rangeOfCharacterFromSet:nonDigits].location != NSNotFound ||
        port < 1 || port > 65535) {
        _resultLabel.textColor = NSColor.systemRedColor;
        _resultLabel.stringValue = @"Enter a valid port number from 1 to 65535.";
        [self.window makeFirstResponder:_portField];
        return nil;
    }

    NSInteger protocolIndex = _protocolPopup.indexOfSelectedItem;
    BOOL ssh = protocolIndex == 0;
    Server *server = _editing ?: [[Server alloc] init];
    server.protocol = ssh ? @"SSH" : (protocolIndex == 1 ? @"RDP" : @"VNC");
    NSString *name = [_nameField.stringValue stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    server.name = name.length ? name : host;
    server.host = host;
    server.port = port;
    NSString *user = [_userField.stringValue stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    server.user = protocolIndex == 2 ? @"" : (user.length ? user : @"root");
    server.usePassword = ssh && (_authPopup.indexOfSelectedItem == 0);
    server.keyPath = [_keyPathField.stringValue stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if (!ssh) {
        [server setPasswordPlain:@""];
        [server setPassphrasePlain:@""];
        server.keyPath = @"";
    } else {
        if (_passwordField.stringValue.length || server.usePassword)
            [server setPasswordPlain:_passwordField.stringValue];
        if (_passphraseField.stringValue.length || !server.usePassword)
            [server setPassphrasePlain:_passphraseField.stringValue];
        if (!server.usePassword) [server setPasswordPlain:@""];
        if (server.usePassword) [server setPassphrasePlain:@""];
    }
    return server;
}

- (void)test:(id)sender {
    Server *server = [self collectServer];
    if (!server) return;
    _testButton.enabled = NO;
    _resultLabel.textColor = NSColor.secondaryLabelColor;
    _resultLabel.stringValue = @"Testing connection…";
    __weak typeof(self) weakSelf = self;
    [Probe testServer:server done:^(ServerStats *stats) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.testButton.enabled = YES;
        if (!stats.online) {
            self.resultLabel.textColor = NSColor.systemRedColor;
            self.resultLabel.stringValue = stats.err ?: @"Connection failed.";
        } else {
            self.resultLabel.textColor = NSColor.systemGreenColor;
            if ([server.protocol isEqualToString:@"VNC"])
                self.resultLabel.stringValue = @"VNC service detected.";
            else if ([server.protocol isEqualToString:@"RDP"])
                self.resultLabel.stringValue = @"RDP server responded.";
            else
                self.resultLabel.stringValue = [NSString stringWithFormat:@"Connected — %@%@",
                    stats.osLabel ?: @"SSH",
                    stats.memTotal ? [NSString stringWithFormat:@" · %@ RAM",
                                      SBFormatBytes(stats.memTotal)] : @""];
        }
    }];
}

- (void)save:(id)sender {
    Server *server = [self collectServer];
    if (!server) return;
    void (^callback)(Server *) = _onSave;
    [self.window.sheetParent endSheet:self.window];
    if (callback) callback(server);
}

- (void)openTerminal:(id)sender {
    Server *server = [self collectServer];
    if (!server || ![server.protocol isEqualToString:@"SSH"]) return;
    void (^callback)(Server *) = self.onOpenTerminal;
    [self.window.sheetParent endSheet:self.window];
    if (callback) callback(server);
}

- (void)cancel:(id)sender {
    void (^callback)(void) = _onCancel;
    [self.window.sheetParent endSheet:self.window];
    if (callback) callback();
}

- (void)beginSheetInWindow:(NSWindow *)window
                    onSave:(void (^)(Server *server))onSave
                  onCancel:(void (^)(void))onCancel {
    _onSave = onSave;
    _onCancel = onCancel;
    [window beginSheet:self.window completionHandler:nil];
}

@end
