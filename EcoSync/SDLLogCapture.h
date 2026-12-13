#import <SmartDeviceLink/SDLLogConfiguration.h>
#import <SmartDeviceLink/SDLRPCMessage.h>
#import <SmartDeviceLink/SDLDisplayCapabilities.h>
#import <SmartDeviceLink/SDLMediaClockFormat.h>

NS_ASSUME_NONNULL_BEGIN
void EcoSyncConfigureSDLLogging(SDLLogConfiguration *configuration, void (^onEvent)(NSString *formattedLog));
NSNumber * _Nullable EcoSyncSDLCorrelation(SDLRPCMessage * _Nullable message);
NSArray<SDLTextField *> *EcoSyncSDLTextFields(SDLDisplayCapabilities *display);
NSArray<SDLMediaClockFormat> *EcoSyncSDLClockFormats(SDLDisplayCapabilities *display);
BOOL EcoSyncSDLGraphicsSupported(SDLDisplayCapabilities *display);
NSDictionary<NSString *, id> *EcoSyncSDLSerializedParameters(SDLRPCMessage *message);
NS_ASSUME_NONNULL_END
