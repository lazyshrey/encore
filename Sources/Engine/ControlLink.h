// ControlLink: the persistent RFCOMM link that carries the earbuds' settings protocol.
// It uses its own bluetoothd session, so it works the same whether macOS or the streaming engine holds the audio link,
// and it follows the Bluetooth link on its own: opens when the buds connect, reopens after a drop.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ControlLinkState) {
    ControlLinkStateAbsent,      // The buds have no Bluetooth link to this Mac
    ControlLinkStateOpening,     // Linked; opening the channel
    ControlLinkStateOpen,
    ControlLinkStateUnavailable, // Linked, but the channel keeps being refused
};

// Main queue only
@interface ControlLink : NSObject
@property (nonatomic, readonly) ControlLinkState state;
@property (nonatomic, copy, nullable) void (^stateHandler)(ControlLinkState state);
@property (nonatomic, copy, nullable) void (^dataHandler)(NSData *data);
// address: "aa-bb-cc-dd-ee-ff"; services: 128-bit UUIDs, tried in order
- (instancetype)initWithAddress:(NSString *)address services:(NSArray<NSString *> *)services;
- (void)start;
- (void)stop;
// Drops the channel and opens it again (no answer from the buds)
- (void)reopen;
// While held the channel is closed and stays closed, without a state change: any open channel keeps the Bluetooth link up,
// and handing the earbuds back to macOS needs it to go down. Letting go opens the channel again
@property (nonatomic) BOOL held;
- (BOOL)send:(NSData *)data;
@end

NS_ASSUME_NONNULL_END
