#import <Cocoa/Cocoa.h>
#import "Model.h"
#import "VTScreen.h"

// Owns one PTY running `ssh -tt` to a server.
@interface TerminalSession : NSObject
@property (readonly, strong) VTScreen *screen;
@property (copy) void (^onOutput)(void);   // called on main queue when screen changed
@property (copy) void (^onEnded)(NSString *reason);
- (instancetype)initWithServer:(Server *)srv;
- (BOOL)isRunning;
- (void)writeString:(NSString *)s;
- (void)shutdown;
@end

// NSTextView that forwards key events to the session instead of editing text.
@interface TermTextView : NSTextView
@property (weak) TerminalSession *session;
@end

// Convenience: scroll view + text view wired to a session.
@interface TerminalView : NSScrollView
- (void)attachSession:(TerminalSession *)session;
@end
