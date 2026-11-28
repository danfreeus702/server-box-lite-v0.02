#import <Cocoa/Cocoa.h>
#import "Model.h"

@interface StatsView : NSView
@property (strong) Server *server;
@property (strong) ServerStats *stats;
@property (nonatomic) BOOL probing;
- (void)reload;   // call after changing server/stats
@end
