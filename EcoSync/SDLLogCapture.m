#import "SDLLogCapture.h"
#import <SmartDeviceLink/SDLLogTarget.h>
#import <SmartDeviceLink/SDLRPCRequest.h>
#import <SmartDeviceLink/SDLRPCResponse.h>

@interface EcoSyncSDLLogTarget : NSObject <SDLLogTarget>
@property (nonatomic, copy, nullable) void (^onEvent)(NSString *formattedLog);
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
    self.onEvent(message);
  }
}
@end

void EcoSyncConfigureSDLLogging(SDLLogConfiguration *configuration, void (^onEvent)(NSString *formattedLog)) {
  EcoSyncSDLLogTarget *target = [[EcoSyncSDLLogTarget alloc] init];
  target.onEvent = onEvent;
  configuration.targets = [NSSet setWithObject:target];
  configuration.globalLogLevel = SDLLogLevelWarning;
  configuration.formatType = SDLLogFormatTypeDefault;
  configuration.disableAssertions = YES;
}

// SDL 7.6.1 declares these getters nonnull but returns nil for missing headers.
NSNumber * _Nullable EcoSyncSDLCorrelation(SDLRPCMessage * _Nullable message) {
  if ([message isKindOfClass:SDLRPCResponse.class]) {
    return ((SDLRPCResponse *)message).correlationID;
  }
  if ([message isKindOfClass:SDLRPCRequest.class]) {
    return ((SDLRPCRequest *)message).correlationID;
  }
  return nil;
}

// Legacy template replies may omit properties the SDK marks as nonnull.
NSArray<SDLTextField *> *EcoSyncSDLTextFields(SDLDisplayCapabilities *display) {
  return display.textFields ?: @[];
}

NSArray<SDLMediaClockFormat> *EcoSyncSDLClockFormats(SDLDisplayCapabilities *display) {
  return display.mediaClockFormats ?: @[];
}

BOOL EcoSyncSDLGraphicsSupported(SDLDisplayCapabilities *display) {
  return display.graphicSupported.boolValue;
}

NSDictionary<NSString *, id> *EcoSyncSDLSerializedParameters(SDLRPCMessage *message) {
  return [message serializeAsDictionary:2];
}
