#import "AppDelegate.h"
#import "Model.h"
#import "Store.h"
#import "Probe.h"
#import "StatsView.h"
#import "TerminalView.h"
#import "AddSheetController.h"

@interface AppDelegate ()
@property (strong) NSWindow *window;
@property (strong) NSSplitView *split;
@property (strong) NSTableView *table;
@property (strong) NSMutableArray<Server *> *servers;
@property (strong) NSMutableArray<Server *> *terminalServers;
@property (strong) NSMutableArray<Server *> *filteredServers;
@property (strong) NSMutableDictionary<NSString *, ServerStats *> *stats; // uid -> stats
@property (strong) NSMutableSet<NSString *> *probing;                     // uid set
@property (strong) NSMutableDictionary<NSString *, TerminalSession *> *sessions;
@property (strong) StatsView *statsView;
@property (strong) TerminalView *termView;
@property (strong) NSSegmentedControl *detailTabs;
@property (strong) NSButton *closeTerminalButton;
@property (strong) NSTimer *timer;
@property (strong) NSPopUpButton *intervalPopup;
@property (strong) NSSearchField *searchField;
@property (strong) NSTextField *detailTitle;
@property (strong) NSTextField *detailStatus;
@property (strong) AddSheetController *connectionSheet;
@property (strong) NSButton *connectButton;
@property (nonatomic) NSInteger selectedIndex;
@property (nonatomic) BOOL detailIsTerminal;
@property (copy) NSString *activeTerminalUID;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    NSArray *loaded = [[Store shared] loadServers];
    _servers = [loaded mutableCopy] ?: [NSMutableArray array];
    _filteredServers = [_servers mutableCopy];
    _terminalServers = [NSMutableArray array];
    _stats = [NSMutableDictionary dictionary];
    _probing = [NSMutableSet set];
    _sessions = [NSMutableDictionary dictionary];
    _selectedIndex = -1;

    [self buildWindow];
    [self buildMenu];
    [self rebuildTable];
    [self selectServer:0];

    [self setIntervalFromPopup:_intervalPopup]; // starts timer (10s default)
    [self probeAll:nil];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }

#pragma mark - UI construction

- (void)buildWindow {
    NSRect frame = NSMakeRect(0, 0, 1280, 680);
    _window = [[NSWindow alloc] initWithContentRect:frame
                                          styleMask:NSWindowStyleMaskTitled |
                                                    NSWindowStyleMaskClosable |
                                                    NSWindowStyleMaskMiniaturizable |
                                                    NSWindowStyleMaskResizable
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = @"Server Box Lite";
    _window.minSize = NSMakeSize(1020, 520);
    [_window center];

    _split = [[NSSplitView alloc] initWithFrame:_window.contentView.bounds];
    _split.vertical = YES;
    _split.dividerStyle = NSSplitViewDividerStyleThin;
    _split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _split.delegate = (id<NSSplitViewDelegate>)self;
    [_window.contentView addSubview:_split];

    // ----- sidebar -----
    NSView *side = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 250, 680)];
    side.autoresizingMask = NSViewHeightSizable;

    NSView *sideHeader = [[NSView alloc] initWithFrame:NSMakeRect(0, 622, 250, 58)];
    sideHeader.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [side addSubview:sideHeader];

    NSTextField *sideTitle = [NSTextField labelWithString:@"CONNECTIONS"];
    sideTitle.frame = NSMakeRect(14, 34, 222, 16);
    sideTitle.font = [NSFont systemFontOfSize:10 weight:NSFontWeightBold];
    sideTitle.textColor = NSColor.secondaryLabelColor;
    [sideHeader addSubview:sideTitle];

    _searchField = [[NSSearchField alloc] initWithFrame:NSMakeRect(12, 6, 226, 26)];
    _searchField.placeholderString = @"Search connections";
    _searchField.autoresizingMask = NSViewWidthSizable;
    [_searchField setTarget:self];
    [_searchField setAction:@selector(searchChanged:)];
    [sideHeader addSubview:_searchField];

    _table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"srv"];
    col.width = 238;
    [_table addTableColumn:col];
    _table.headerView = nil;
    _table.rowHeight = 58;
    _table.style = NSTableViewStyleInset;
    _table.allowsEmptySelection = YES;
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.doubleAction = @selector(doubleClickedRow:);
    NSScrollView *tsv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 54, 250, 568)];
    tsv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    tsv.documentView = _table;
    tsv.hasVerticalScroller = YES;
    [side addSubview:tsv];

    NSButton *addBtn = [NSButton buttonWithTitle:@"＋" target:self action:@selector(addServer:)];
    addBtn.frame = NSMakeRect(10, 8, 34, 28);
    addBtn.toolTip = @"Add server";
    [side addSubview:addBtn];

    NSButton *delBtn = [NSButton buttonWithTitle:@"－" target:self action:@selector(deleteServer:)];
    delBtn.frame = NSMakeRect(48, 8, 34, 28);
    delBtn.toolTip = @"Remove selected server";
    [side addSubview:delBtn];

    NSButton *refreshBtn = [NSButton buttonWithTitle:@"Refresh" target:self action:@selector(probeAll:)];
    refreshBtn.frame = NSMakeRect(250 - 88, 8, 78, 28);
    refreshBtn.bezelColor = NSColor.controlAccentColor;
    [side addSubview:refreshBtn];

    [_split addSubview:side];
    [_split setHoldingPriority:NSLayoutPriorityDefaultHigh + 1 forSubviewAtIndex:0];

    // ----- detail -----
    NSView *detail = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1010, 620)];
    detail.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    NSView *detailHeader = [[NSView alloc] initWithFrame:NSMakeRect(0, detail.bounds.size.height - 96, detail.bounds.size.width, 96)];
    detailHeader.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [detail addSubview:detailHeader];

    _detailTitle = [NSTextField labelWithString:@"Server overview"];
    _detailTitle.frame = NSMakeRect(18, 58, 420, 24);
    _detailTitle.font = [NSFont systemFontOfSize:18 weight:NSFontWeightSemibold];
    _detailTitle.autoresizingMask = NSViewWidthSizable;
    [detailHeader addSubview:_detailTitle];

    _detailStatus = [NSTextField labelWithString:@"No connection selected"];
    _detailStatus.frame = NSMakeRect(18, 39, 420, 17);
    _detailStatus.font = [NSFont systemFontOfSize:11.5];
    _detailStatus.textColor = NSColor.secondaryLabelColor;
    _detailStatus.autoresizingMask = NSViewWidthSizable;
    [detailHeader addSubview:_detailStatus];

    _detailTabs = [NSSegmentedControl segmentedControlWithLabels:@[@"Overview"]
                                                    trackingMode:NSSegmentSwitchTrackingSelectOne
                                                          target:self
                                                          action:@selector(tabChanged:)];
    _detailTabs.frame = NSMakeRect(18, 8, 580, 26);
    _detailTabs.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _detailTabs.selectedSegment = 0;
    [detail addSubview:_detailTabs];

    _connectButton = [NSButton buttonWithTitle:@"Open Terminal" target:self action:@selector(connectSelected:)];
    _connectButton.frame = NSMakeRect(610, 8, 138, 26);
    _connectButton.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    _connectButton.enabled = NO;
    [detail addSubview:_connectButton];

    _closeTerminalButton = [NSButton buttonWithTitle:@"Close Tab"
                                               target:self
                                               action:@selector(closeCurrentTerminalTab:)];
    _closeTerminalButton.frame = NSMakeRect(754, 8, 86, 26);
    _closeTerminalButton.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    _closeTerminalButton.enabled = NO;
    [detail addSubview:_closeTerminalButton];

    NSTextField *ivLabel = [NSTextField labelWithString:@"Auto-refresh:"];
    ivLabel.font = [NSFont systemFontOfSize:11.5];
    ivLabel.textColor = NSColor.secondaryLabelColor;
    ivLabel.frame = NSMakeRect(detail.bounds.size.width - 220, 50, 88, 18);
    ivLabel.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    ivLabel.alignment = NSTextAlignmentRight;
    [detail addSubview:ivLabel];

    _intervalPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(detail.bounds.size.width - 126, 46, 112, 24)
                                                pullsDown:NO];
    [_intervalPopup addItemsWithTitles:@[@"Off", @"5 s", @"10 s", @"30 s", @"60 s"]];
    [_intervalPopup selectItemAtIndex:2];
    _intervalPopup.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [_intervalPopup setTarget:self];
    [_intervalPopup setAction:@selector(setIntervalFromPopup:)];
    [detail addSubview:_intervalPopup];

    _statsView = [[StatsView alloc] initWithFrame:NSMakeRect(0, 0, 1010, 680 - 96)];
    _statsView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [detail addSubview:_statsView];

    _termView = [[TerminalView alloc] initWithFrame:NSMakeRect(0, 0, 1010, 680 - 96)];
    _termView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _termView.hidden = YES;
    [detail addSubview:_termView];

    [_split addSubview:detail];
    [_split setPosition:270 ofDividerAtIndex:0];

    [_window makeFirstResponder:_table];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)buildMenu {
    NSMenu *m = [[NSMenu alloc] init];

    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    [m addItem:appItem];
    NSMenu *app = [[NSMenu alloc] initWithTitle:@"Server Box Lite"];
    [app addItemWithTitle:@"About Server Box Lite" action:@selector(showAbout:) keyEquivalent:@""];
    [app addItem:[NSMenuItem separatorItem]];
    NSMenuItem *hide = [[NSMenuItem alloc] initWithTitle:@"Hide" action:@selector(hide:) keyEquivalent:@"h"];
    [app addItem:hide];
    [app addItem:[NSMenuItem separatorItem]];
    [app addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = app;

    NSMenuItem *editItem = [[NSMenuItem alloc] init];
    [m addItem:editItem];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
    [edit addItemWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@"Z"];
    [edit addItem:[NSMenuItem separatorItem]];
    [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = edit;

    NSMenuItem *viewItem = [[NSMenuItem alloc] init];
    [m addItem:viewItem];
    NSMenu *view = [[NSMenu alloc] initWithTitle:@"View"];
    [view addItemWithTitle:@"Refresh Now" action:@selector(probeAll:) keyEquivalent:@"r"];
    [view addItem:[NSMenuItem separatorItem]];
    viewItem.submenu = view;

    NSApp.mainMenu = m;
}

- (void)showAbout:(id)sender {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"Server Box Lite";
    a.informativeText = @"A lightweight SSH server dashboard built for older Intel Macs "
                         "(no Metal required).\n\nVersion 1.0.0";
    [a runModal];
}

#pragma mark - table

- (IBAction)searchChanged:(NSSearchField *)sender {
    [self rebuildTable];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv {
    return _filteredServers.count;
}

- (NSView *)tableView:(NSTableView *)tv viewForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    NSTableCellView *cell = [tv makeViewWithIdentifier:@"cell" owner:nil];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = @"cell";
        NSTextField *t1 = [NSTextField labelWithString:@""];
        t1.tag = 1;
        t1.font = [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold];
        t1.frame = NSMakeRect(4, 22, 210, 18);
        t1.autoresizingMask = NSViewWidthSizable;
        [cell addSubview:t1];
        NSTextField *t2 = [NSTextField labelWithString:@""];
        t2.tag = 2;
        t2.font = [NSFont systemFontOfSize:11];
        t2.textColor = NSColor.secondaryLabelColor;
        t2.frame = NSMakeRect(16, 4, 198, 16);
        t2.autoresizingMask = NSViewWidthSizable;
        t2.lineBreakMode = NSLineBreakByTruncatingTail;
        [cell addSubview:t2];
    }
    Server *s = _filteredServers[row];
    ServerStats *st = _stats[s.uid];

    NSTextField *t1 = [cell viewWithTag:1];
    NSTextField *t2 = [cell viewWithTag:2];

    NSString *dot = @"●  ";
    NSColor *dotColor = NSColor.systemGrayColor;
    if (st) dotColor = st.online ? NSColor.systemGreenColor : NSColor.systemRedColor;
    else if ([_probing containsObject:s.uid]) dotColor = NSColor.systemYellowColor;

    NSMutableAttributedString *as = [[NSMutableAttributedString alloc]
        initWithString:dot attributes:@{NSForegroundColorAttributeName: dotColor}];
    [as appendAttributedString:[[NSAttributedString alloc]
        initWithString:s.name ?: s.host
            attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold],
                         NSForegroundColorAttributeName: NSColor.labelColor}]];
    t1.attributedStringValue = as;
    NSString *protocol = [s.protocol uppercaseString] ?: @"SSH";
    t2.stringValue = st && st.online
        ? (![protocol isEqualToString:@"SSH"]
           ? [NSString stringWithFormat:@"%@ · %@", protocol, s.host]
           : [NSString stringWithFormat:@"%@ · CPU %.0f%% · %@", s.host, MIN(st.cpuPercent, 999), SBFormatBytes(st.memUsed)])
        : [NSString stringWithFormat:@"%@ · %@", s.protocol ?: @"SSH", s.host];
    return cell;
}

- (void)rebuildTable {
    NSString *query = [_searchField.stringValue stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!query.length) {
        _filteredServers = [_servers mutableCopy];
    } else {
        _filteredServers = [NSMutableArray array];
        for (Server *server in _servers) {
            NSString *haystack = [NSString stringWithFormat:@"%@ %@ %@",
                                  server.name ?: @"", server.host ?: @"", server.user ?: @""];
            if ([haystack rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound) {
                [_filteredServers addObject:server];
            }
        }
    }
    [_table reloadData];
}

- (void)tableViewSelectionDidChange:(NSNotification *)n {
    NSInteger row = _table.selectedRow;
    if (row < 0 || row >= (NSInteger)_filteredServers.count) {
        [self selectServer:-1];
        return;
    }
    Server *selected = _filteredServers[row];
    for (NSInteger i = 0; i < (NSInteger)_servers.count; i++) {
        if ([_servers[i].uid isEqualToString:selected.uid]) {
            [self selectServer:i];
            break;
        }
    }
}

- (void)doubleClickedRow:(id)sender {
    NSInteger r = _table.clickedRow;
    if (r < 0 || r >= (NSInteger)_filteredServers.count) return;
    Server *selected = _filteredServers[r];
    for (NSInteger i = 0; i < (NSInteger)_servers.count; i++) {
        if ([_servers[i].uid isEqualToString:selected.uid]) {
            [self selectServer:i];
            if (![[selected.protocol uppercaseString] isEqualToString:@"SSH"]) {
                [self connectSelected:nil];
                return;
            }
            break;
        }
    }
    [self editSelectedServer];
}

- (BOOL)tableView:(NSTableView *)tv shouldEditTableColumn:(NSTableColumn *)c row:(NSInteger)row { return NO; }

#pragma mark - selection / detail

- (void)selectServer:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_servers.count) {
        _selectedIndex = -1;
        _statsView.server = nil;
        _statsView.stats = nil;
        _connectButton.enabled = NO;
        [_statsView reload];
        if (!_activeTerminalUID.length) {
            _detailTitle.stringValue = @"Server overview";
            _detailStatus.stringValue = @"No connection selected";
            _detailTabs.selectedSegment = 0;
            _detailIsTerminal = NO;
            _termView.hidden = YES;
            _statsView.hidden = NO;
        }
        return;
    }
    _selectedIndex = row;
    Server *s = _servers[row];
    _detailTitle.stringValue = s.name ?: s.host;
    NSString *protocol = [s.protocol uppercaseString] ?: @"SSH";
    _connectButton.enabled = YES;
    [_connectButton setTitle:[protocol isEqualToString:@"SSH"] ? @"Open Terminal"
                           : [NSString stringWithFormat:@"Connect %@", protocol]];
    if ([protocol isEqualToString:@"SSH"]) {
        _detailStatus.stringValue = [NSString stringWithFormat:@"%@ · %@",
                                     s.host, s.usePassword ? @"password" : @"SSH key"];
    } else {
        NSInteger defaultPort = [protocol isEqualToString:@"RDP"] ? 3389 : 5900;
        _detailStatus.stringValue = [NSString stringWithFormat:@"%@ · %@:%ld",
                                     protocol, s.host, (long)(s.port ?: defaultPort)];
    }
    _statsView.server = s;
    _statsView.stats = _stats[s.uid];
    [_statsView reload];
    if (_activeTerminalUID.length) {
        if ([protocol isEqualToString:@"SSH"])
            [self openTerminalForServer:s];
        else
            [self showOverviewTab];
    }
}

- (void)updateTerminalTabs {
    [_detailTabs setSegmentCount:(NSInteger)_terminalServers.count + 1];
    [_detailTabs setLabel:@"Overview" forSegment:0];

    NSInteger selected = 0;
    for (NSUInteger i = 0; i < _terminalServers.count; i++) {
        Server *server = _terminalServers[i];
        NSString *label = server.name.length ? server.name : server.host;
        [_detailTabs setLabel:label forSegment:(NSInteger)i + 1];
        if ([server.uid isEqualToString:_activeTerminalUID])
            selected = (NSInteger)i + 1;
    }

    _detailTabs.selectedSegment = selected;
    _closeTerminalButton.enabled = selected > 0;
}

- (void)showOverviewTab {
    _activeTerminalUID = nil;
    _detailIsTerminal = NO;
    _detailTabs.selectedSegment = 0;
    _closeTerminalButton.enabled = NO;
    _termView.hidden = YES;
    _statsView.hidden = NO;
    [self selectServer:_selectedIndex];
}

- (void)tabChanged:(id)sender {
    NSInteger segment = _detailTabs.selectedSegment;
    if (segment <= 0) {
        [self showOverviewTab];
        return;
    }

    NSUInteger index = (NSUInteger)(segment - 1);
    if (index >= _terminalServers.count) {
        [self showOverviewTab];
        return;
    }

    Server *server = _terminalServers[index];
    _activeTerminalUID = server.uid;
    _detailIsTerminal = YES;
    _detailTitle.stringValue = server.name.length ? server.name : server.host;
    _detailStatus.stringValue = [NSString stringWithFormat:@"SSH · %@:%ld",
                                 server.host, (long)(server.port ?: 22)];
    _termView.hidden = NO;
    _statsView.hidden = YES;
    _closeTerminalButton.enabled = YES;
    [self ensureSessionFor:server];
    [_window makeFirstResponder:_termView];
}

- (void)ensureSessionFor:(Server *)s {
    TerminalSession *sess = _sessions[s.uid];
    if (!sess || !sess.isRunning) {
        sess = [[TerminalSession alloc] initWithServer:s];
        NSString *uid = [s.uid copy];
        __weak typeof(self) weakSelf = self;
        __weak TerminalSession *weakSession = sess;
        sess.onEnded = ^(NSString *reason) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (strongSelf->_sessions[uid] == weakSession)
                [strongSelf->_sessions removeObjectForKey:uid];
            if ([strongSelf.activeTerminalUID isEqualToString:uid])
                strongSelf.detailStatus.stringValue =
                    [NSString stringWithFormat:@"SSH session ended: %@", reason ?: @"disconnected"];
        };
        _sessions[s.uid] = sess;
    }
    [_termView attachSession:sess];
}

- (void)openTerminalForServer:(Server *)server {
    if (!server || ![[server.protocol uppercaseString] isEqualToString:@"SSH"]) return;

    BOOL saved = NO;
    for (Server *existing in _servers) {
        if ([existing.uid isEqualToString:server.uid]) {
            saved = YES;
            break;
        }
    }
    if (!saved) [_table deselectAll:nil];

    NSUInteger index = [_terminalServers indexOfObjectPassingTest:
        ^BOOL(Server *item, NSUInteger idx, BOOL *stop) {
            return [item.uid isEqualToString:server.uid];
        }];
    if (index == NSNotFound) {
        [_terminalServers addObject:server];
        index = _terminalServers.count - 1;
    } else {
        _terminalServers[index] = server;
    }

    _activeTerminalUID = server.uid;
    [self updateTerminalTabs];
    _detailTabs.selectedSegment = (NSInteger)index + 1;
    [self tabChanged:_detailTabs];
}

- (void)closeCurrentTerminalTab:(id)sender {
    NSInteger segment = _detailTabs.selectedSegment;
    if (segment <= 0) return;

    NSUInteger index = (NSUInteger)(segment - 1);
    if (index >= _terminalServers.count) return;
    NSString *uid = _terminalServers[index].uid;
    [_sessions[uid] shutdown];
    [_sessions removeObjectForKey:uid];
    [_terminalServers removeObjectAtIndex:index];
    _activeTerminalUID = nil;
    [self updateTerminalTabs];
    [self showOverviewTab];
}

- (void)removeTerminalTabForUID:(NSString *)uid {
    if (!uid.length) return;
    [_sessions[uid] shutdown];
    [_sessions removeObjectForKey:uid];
    NSUInteger index = [_terminalServers indexOfObjectPassingTest:
        ^BOOL(Server *item, NSUInteger idx, BOOL *stop) {
            return [item.uid isEqualToString:uid];
        }];
    if (index == NSNotFound) return;

    BOOL wasActive = [_activeTerminalUID isEqualToString:uid];
    [_terminalServers removeObjectAtIndex:index];
    if (wasActive) _activeTerminalUID = nil;
    [self updateTerminalTabs];
    if (wasActive) [self showOverviewTab];
}

#pragma mark - actions

- (void)connectSelected:(id)sender {
    if (_selectedIndex < 0 || _selectedIndex >= (NSInteger)_servers.count) return;
    Server *server = _servers[_selectedIndex];
    NSString *protocol = [server.protocol uppercaseString];
    if ([protocol isEqualToString:@"RDP"]) {
        [self openRDP:server];
    } else if ([protocol isEqualToString:@"VNC"]) {
        [self openVNC:server];
    } else {
        [self openTerminalForServer:server];
    }
}

- (void)releaseConnectionSheetAfterDismissal:(AddSheetController *)sheet {
    __weak typeof(self) weakSelf = self;
    __weak AddSheetController *weakSheet = sheet;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (weakSelf.connectionSheet == weakSheet)
            weakSelf.connectionSheet = nil;
    });
}

- (void)openRDP:(Server *)server {
    NSString *address = [NSString stringWithFormat:@"full%%20address=s%%3A%@%%3A%ld",
                         server.host, (long)(server.port ?: 3389)];
    if (server.user.length) {
        address = [address stringByAppendingFormat:@"&username=s%%3A%@",
                   [server.user stringByReplacingOccurrencesOfString:@" " withString:@"%20"]];
    }
    NSURL *url = [NSURL URLWithString:[@"rdp://" stringByAppendingString:address]];
    NSArray *handlers = [[NSWorkspace sharedWorkspace] URLsForApplicationsToOpenURL:url];
    if (!handlers.count) {
        NSAlert *a = [[NSAlert alloc] init];
        a.messageText = @"RDP client not found";
        a.informativeText = @"Install Microsoft Remote Desktop or another app that registers the rdp:// URL scheme.";
        [a addButtonWithTitle:@"OK"];
        [a runModal];
        return;
    }
    [[NSWorkspace sharedWorkspace] openURL:url];
}

- (void)openVNC:(Server *)server {
    NSString *host = server.host ?: @"";
    if ([host containsString:@":"] && ![host hasPrefix:@"["])
        host = [NSString stringWithFormat:@"[%@]", host];
    NSInteger port = server.port ?: 5900;
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"vnc://%@:%ld",
                                       host, (long)port]];
    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    if (!url || ![workspace URLsForApplicationsToOpenURL:url].count) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"VNC client not found";
        alert.informativeText = @"Install or enable Screen Sharing, or install a VNC viewer that supports vnc:// links.";
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
        return;
    }
    if (![workspace openURL:url]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Could not open VNC connection";
        alert.informativeText = @"The registered VNC client could not be launched.";
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
    }
}

- (void)addServer:(id)sender {
    AddSheetController *sheet = [[AddSheetController alloc] initWithServer:nil];
    self.connectionSheet = sheet;
    __weak typeof(self) wself = self;
    __weak AddSheetController *weakSheet = sheet;
    sheet.onOpenTerminal = ^(Server *server) {
        __strong typeof(wself) strongSelf = wself;
        if (!strongSelf) return;
        [strongSelf openTerminalForServer:server];
        [strongSelf releaseConnectionSheetAfterDismissal:weakSheet];
    };
    [sheet beginSheetInWindow:_window
                       onSave:^(Server *srv) {
        __strong typeof(wself) strongSelf = wself;
        if (!strongSelf) return;
        [strongSelf.servers addObject:srv];
        [[Store shared] saveServers:strongSelf.servers];
        [strongSelf rebuildTable];
        [strongSelf.table selectRowIndexes:[NSIndexSet indexSetWithIndex:strongSelf.servers.count - 1]
                 byExtendingSelection:NO];
        [strongSelf probeServer:srv];
        [strongSelf releaseConnectionSheetAfterDismissal:weakSheet];
    } onCancel:^{
        [wself releaseConnectionSheetAfterDismissal:weakSheet];
    }];
}

- (void)editSelectedServer {
    if (_selectedIndex < 0 || _selectedIndex >= (NSInteger)_servers.count) return;
    Server *s = _servers[_selectedIndex];
    AddSheetController *sheet = [[AddSheetController alloc] initWithServer:s];
    self.connectionSheet = sheet;
    __weak typeof(self) wself = self;
    __weak AddSheetController *weakSheet = sheet;
    sheet.onOpenTerminal = ^(Server *server) {
        __strong typeof(wself) strongSelf = wself;
        if (!strongSelf) return;
        [strongSelf openTerminalForServer:server];
        [strongSelf releaseConnectionSheetAfterDismissal:weakSheet];
    };
    [sheet beginSheetInWindow:_window
                       onSave:^(Server *srv) {
        __strong typeof(wself) strongSelf = wself;
        if (!strongSelf) return;
        [[Store shared] saveServers:strongSelf.servers];
        [strongSelf rebuildTable];
        [strongSelf probeServer:srv];
        [strongSelf releaseConnectionSheetAfterDismissal:weakSheet];
    } onCancel:^{
        [wself releaseConnectionSheetAfterDismissal:weakSheet];
    }];
}

- (void)deleteServer:(id)sender {
    if (_selectedIndex < 0 || _selectedIndex >= (NSInteger)_servers.count) return;
    Server *s = _servers[_selectedIndex];
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = [NSString stringWithFormat:@"Remove “%@”?", s.name];
    a.informativeText = @"The saved credentials for this server will be removed too.";
    [a addButtonWithTitle:@"Remove"];
    [a addButtonWithTitle:@"Cancel"];
    if ([a runModal] != NSAlertFirstButtonReturn) return;

    [self removeTerminalTabForUID:s.uid];
    [_stats removeObjectForKey:s.uid];
    [_servers removeObjectAtIndex:_selectedIndex];
    [[Store shared] saveServers:_servers];
    _selectedIndex = -1;
    [self rebuildTable];
    [self selectServer:MIN(_selectedIndex, (NSInteger)_servers.count - 1)];
    [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:MAX(self.selectedIndex, 0)]
           byExtendingSelection:NO];
}

#pragma mark - probing

- (void)probeAll:(id)sender {
    for (Server *s in _servers) [self probeServer:s];
}

- (void)probeServer:(Server *)s {
    if ([_probing containsObject:s.uid]) return;
    [_probing addObject:s.uid];
    if (_selectedIndex >= 0 && _selectedIndex < (NSInteger)_servers.count &&
        [_servers[_selectedIndex].uid isEqualToString:s.uid]) {
        _statsView.probing = YES;
        _detailStatus.stringValue = [NSString stringWithFormat:@"Checking %@…", s.host];
        [_statsView reload];
    }
    [_table reloadData];
    __weak typeof(self) wself = self;
    [Probe probeServer:s done:^(ServerStats *st) {
        [wself probeFinished:s stats:st];
    }];
}

- (void)probeFinished:(Server *)s stats:(ServerStats *)st {
    [_probing removeObject:s.uid];
    if (!st.online) {
        // keep previous good stats? we show the error instead
        _stats[s.uid] = st;
    } else {
        _stats[s.uid] = st;
    }
    if (_selectedIndex >= 0 && _selectedIndex < (NSInteger)_servers.count &&
        [_servers[_selectedIndex].uid isEqualToString:s.uid]) {
        _statsView.probing = NO;
        _statsView.stats = _stats[s.uid];
        _detailStatus.stringValue = st.online
            ? [NSString stringWithFormat:@"Online · updated just now · %@", s.host]
            : [NSString stringWithFormat:@"Offline · %@", s.host];
        [_statsView reload];
    }
    [_table reloadData];
}

#pragma mark - refresh timer

- (IBAction)setIntervalFromPopup:(NSPopUpButton *)sender { [self applyInterval]; }

- (void)applyInterval {
    [_timer invalidate];
    _timer = nil;
    NSInteger idx = _intervalPopup ? _intervalPopup.indexOfSelectedItem : 2;
    NSTimeInterval secs = 0;
    switch (idx) {
        case 0: secs = 0; break;      // manual
        case 1: secs = 5; break;
        default: case 2: secs = 10; break;
        case 3: secs = 30; break;
        case 4: secs = 60; break;
    }
    if (secs > 0) {
        __weak typeof(self) wself = self;
        _timer = [NSTimer scheduledTimerWithTimeInterval:secs repeats:YES block:^(NSTimer *t) {
            [wself probeAll:nil];
        }];
    }
}

#pragma mark - splitview delegate

- (CGFloat)splitView:(NSSplitView *)sv constrainMinCoordinate:(CGFloat)min ofSubviewAtDividerIndex:(NSInteger)i {
    return 200;
}
- (CGFloat)splitView:(NSSplitView *)sv constrainMaxCoordinate:(CGFloat)max ofSubviewAtDividerIndex:(NSInteger)i {
    return 380;
}
- (BOOL)splitView:(NSSplitView *)sv shouldCollapseSubview:(NSView *)subview forDividerIndex:(NSInteger)i {
    return NO;
}

@end
