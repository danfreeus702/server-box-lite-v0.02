#import <Foundation/Foundation.h>
#import "Model.h"

@interface Store : NSObject
+ (instancetype)shared;
- (NSArray<Server *> *)loadServers;
- (void)saveServers:(NSArray<Server *> *)servers;
- (NSString *)knownHostsPath;
- (NSString *)supportDir;
@end
