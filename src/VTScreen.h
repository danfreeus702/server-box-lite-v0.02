#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

// Minimal VT100/xterm-style screen: char grid with SGR colors, cursor control,
// clear/erase sequences, and OSC title stripping. Good enough for shells, top,
// vim-lite editing sessions, and most TUI output.
@interface VTScreen : NSObject
@property (nonatomic) NSInteger cols;   // grid width
@property (nonatomic) NSInteger rows;   // visible height
- (instancetype)initWithCols:(NSInteger)cols rows:(NSInteger)rows;
- (void)feed:(NSData *)data;                       // bytes from the PTY
- (NSAttributedString *)attributedString;          // current visible content
- (NSInteger)cursorCol;
- (NSInteger)cursorRowFromBottom;                  // 0 = last visible row
- (void)clear;
@end
