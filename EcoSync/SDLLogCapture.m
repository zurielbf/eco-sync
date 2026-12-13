#import "SDLLogCapture.h"
#import <SmartDeviceLink/SDLLogTarget.h>

@interface EcoSyncSDLLogTarget : NSObject <SDLLogTarget>
@property (nonatomic, copy, nullable) void (^onEvent)(void);
@end

@implementation EcoSyncSDLLogTarget
+ (id<SDLLogTarget>)logger {
  return [[self alloc] init];
}

- (BOOL)setupLogger {
  return YES;
}

- (void)teardownLogger {}

- (void)logWithLog:(SDLLogModel *)log formattedLog:(NSString *)message {
  // The vendor packages the model as opaque. Its formatted message can contain private RPC data.
  if (self.onEvent != nil) {
    self.onEvent();
  }
}
@end

void EcoSyncConfigureSDLLogging(SDLLogConfiguration *configuration, void (^onEvent)(void)) {
  EcoSyncSDLLogTarget *target = [[EcoSyncSDLLogTarget alloc] init];
  target.onEvent = onEvent;
  configuration.targets = [NSSet setWithObject:target];
  configuration.globalLogLevel = SDLLogLevelWarning;
  configuration.disableAssertions = YES;
}
