#import <Cocoa/Cocoa.h>
int main(int argc, const char **argv) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSRect r = NSMakeRect(0, 0, 300, 200);
        NSWindow *w = [[NSWindow alloc] initWithContentRect:r styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        [w setTitle:@"Smoke Test"];
        NSTextField *tf = [NSTextField labelWithString:@"AppKit works on this hardware"];
        tf.frame = NSMakeRect(20, 80, 260, 40);
        [w.contentView addSubview:tf];
        [w makeKeyAndOrderFront:nil];
        [app activateIgnoringOtherApps:YES];
        // Run 3 seconds then exit cleanly
        [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:NO block:^(NSTimer *t){ [app terminate:nil]; }];
        [app run];
        NSLog(@"SMOKE_OK window=%@ screen=%@", w, [NSScreen screens].count);
    }
    return 0;
}
