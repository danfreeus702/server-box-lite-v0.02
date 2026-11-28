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
@property (strong) NSMutableDictionary<NSString *, ServerStats *> *stats; // uid -> stats
@property (strong) NSMutableSet<NSString *> *probing;                     // uid set
@property (strong) NSMutableDictionary<NSString *, TerminalSession *> *sessions;
@property (strong) StatsView *statsView;
@property (strong) TerminalView *termView;
@property (strong) NSSegmentedControl *detailTabs;
@property (strong) NSTimer *timer;
@property (strong) NSPopUpButton *intervalPopup;
@property (nonatomic) NSInteger selectedIndex;
@property (nonatomic) BOOL detailIsTerminal;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    NSArray *loaded = [[Store shared] loadServers];
    _servers = [loaded mutableCopy] ?: [NSMutableArray array];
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
    NSRect frame = NSMakeRect(0, 0, 980, 620);
    _window = [[NSWindow alloc] initWithContentRect:frame
                                          styleMask:NSWindowStyleMaskTitled |
                                                    NSWindowStyleMaskClosable |
                                                    NSWindowStyleMaskMiniaturizable |
                                                    NSWindowStyleMaskResizable
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = @"Server Box Lite";
    _window.minSize = NSMakeSize(720, 460);
    [_window center];

    _split = [[NSSplitView alloc] initWithFrame:_window.contentView.bounds];
    _split.vertical = YES;
    _split.dividerStyle = NSSplitViewDividerStyleThin;
    _split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _split.delegate = (id<NSSplitViewDelegate>)self;
    [_window.contentView addSubview:_split];

    // ----- sidebar -----
    NSView *side = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 250, 620)];
    side.autoresizingMask = NSViewHeightSizable;

    _table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"srv"];
    col.width = 220;
    [_table addTableColumn:col];
    _table.headerView = nil;
    _table.rowHeight = 46;
    _table.style = NSTableViewStyleInset;
    _table.allowsEmptySelection = YES;
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.doubleAction = @selector(doubleClickedRow:);
    NSScrollView *tsv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 42, 250, 620 - 42 - 42)];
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
    NSView *detail = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 730, 620)];
    detail.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    _detailTabs = [NSSegmentedControl segmentedControlWithLabels:@[@"Dashboard", @"Terminal"]
                                                    trackingMode:NSSegmentSwitchTrackingSelectOne
                                                          target:self
                                                          action:@selector(tabChanged:)];
    _detailTabs.frame = NSMakeRect(16, detail.bounds.size.height - 40, 220, 26);
    _detailTabs.autoresizingMask = NSViewMinYMargin;
    _detailTabs.selectedSegment = 0;
    [detail addSubview:_detailTabs];

    NSTextField *ivLabel = [NSTextField labelWithString:@"Auto-refresh:"];
    ivLabel.font = [NSFont systemFontOfSize:11.5];
    ivLabel.textColor = NSColor.secondaryLabelColor;
    ivLabel.frame = NSMakeRect(detail.bounds.size.width - 220, detail.bounds.size.height - 36, 88, 18);
    ivLabel.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    ivLabel.alignment = NSTextAlignmentRight;
    [detail addSubview:ivLabel];

    _intervalPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(detail.bounds.size.width - 126, detail.bounds.size.height - 40, 112, 24)
                                                pullsDown:NO];
    [_intervalPopup addItemsWithTitles:@[@"Off", @"5 s", @"10 s", @"30 s", @"60 s"]];
    [_intervalPopup selectItemAtIndex:2];
    _intervalPopup.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [_intervalPopup setTarget:self];
    [_intervalPopup setAction:@selector(setIntervalFromPopup:)];
    [detail addSubview:_intervalPopup];

    _statsView = [[StatsView alloc] initWithFrame:NSMakeRect(0, 0, 730, 620 - 46)];
    _statsView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [detail addSubview:_statsView];

    _termView = [[TerminalView alloc] initWithFrame:NSMakeRect(0, 0, 730, 620 - 46)];
    _termView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _termView.hidden = YES;
    [detail addSubview:_termView];

    [_split addSubview:detail];
    [_split setPosition:250 ofDividerAtIndex:0];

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

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv {
    return _servers.count;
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
    Server *s = _servers[row];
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
    t2.stringValue = st && st.online
        ? [NSString stringWithFormat:@"%@ · CPU %.0f%% · %@", s.host, MIN(st.cpuPercent, 999), SBFormatBytes(st.memUsed)]
        : (st && st.err ? st.err : s.host);
    return cell;
}

- (void)rebuildTable {
    [_table reloadData];
}

- (void)tableViewSelectionDidChange:(NSNotification *)n {
    [self selectServer:_table.selectedRow];
}

- (void)doubleClickedRow:(id)sender {
    NSInteger r = _table.clickedRow;
    if (r < 0 || r >= (NSInteger)_servers.count) return;
    if (r != _selectedIndex) {
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:r] byExtendingSelection:NO];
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
        [_statsView reload];
        return;
    }
    _selectedIndex = row;
    Server *s = _servers[row];
    _statsView.server = s;
    _statsView.stats = _stats[s.uid];
    [_statsView reload];
    if (_detailIsTerminal) [self ensureSessionFor:s];
}

- (void)tabChanged:(id)sender {
    BOOL term = (_detailTabs.selectedSegment == 1);
    if (term == _detailIsTerminal) return;
    _detailIsTerminal = term;
    _termView.hidden = !term;
    _statsView.hidden = term;
    if (term) {
        Server *s = (_selectedIndex >= 0 && _selectedIndex < (NSInteger)_servers.count) ? _servers[_selectedIndex] : nil;
        if (s) [self ensureSessionFor:s];
        [_window makeFirstResponder:_termView];
    }
}

- (void)ensureSessionFor:(Server *)s {
    TerminalSession *sess = _sessions[s.uid];
    if (!sess || !sess.isRunning) {
        sess = [[TerminalSession alloc] initWithServer:s];
        sess.onEnded = ^(NSString *reason) {
            // mark in screen
            [self->_sessions removeObjectForKey:s.uid];
        };
        _sessions[s.uid] = sess;
    }
    [_termView attachSession:sess];
}

#pragma mark - actions

- (void)addServer:(id)sender {
    AddSheetController *sheet = [[AddSheetController alloc] initWithServer:nil];
    __weak typeof(self) wself = self;
    [sheet beginSheetInWindow:_window
                       onSave:^(Server *srv) {
        [wself.servers addObject:srv];
        [[Store shared] saveServers:wself.servers];
        [wself rebuildTable];
        [wself.table selectRowIndexes:[NSIndexSet indexSetWithIndex:wself.servers.count - 1]
                 byExtendingSelection:NO];
        [wself probeServer:srv];
    } onCancel:nil];
}

- (void)editSelectedServer {
    if (_selectedIndex < 0 || _selectedIndex >= (NSInteger)_servers.count) return;
    Server *s = _servers[_selectedIndex];
    AddSheetController *sheet = [[AddSheetController alloc] initWithServer:s];
    __weak typeof(self) wself = self;
    [sheet beginSheetInWindow:_window
                       onSave:^(Server *srv) {
        [[Store shared] saveServers:wself.servers];
        [wself rebuildTable];
        [wself probeServer:srv];
    } onCancel:nil];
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

    TerminalSession *sess = _sessions[s.uid];
    [sess shutdown];
    [_sessions removeObjectForKey:s.uid];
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
        [_statsView reload];
    }
    [_table reloadData];
}

#pragma mark - refresh timer

- (IBAction)setIntervalFromPopup:(NSPopUpButton *)sender { [self applyInterval]; }

- (void)applyInterval {
    [_timer invalidate];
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
