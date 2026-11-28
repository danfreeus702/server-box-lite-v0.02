#import <Cocoa/Cocoa.h>
#import "Model.h"

// Sheet for adding or editing a server. On save, calls onSave with the
// completed server (password fields filled in plain, caller persists).
@interface AddSheetController : NSWindowController

@property (copy) void (^onOpenTerminal)(Server *srv);

- (instancetype)initWithServer:(Server *)existing;   // nil = new server
- (void)beginSheetInWindow:(NSWindow *)window
                    onSave:(void (^)(Server *srv))onSave
                  onCancel:(void (^)(void))onCancel;

@end
