#import <Foundation/Foundation.h>
#import "Model.h"

typedef void (^ProbeDone)(ServerStats *stats);

@interface Probe : NSObject
// Runs a stats probe over SSH. `done` is called on the main queue exactly once.
+ (void)probeServer:(Server *)srv done:(ProbeDone)done;
// Quick connectivity/auth test used by the add-server sheet.
+ (void)testServer:(Server *)srv done:(ProbeDone)done;
@end
