#import "ControlLink.h"
#import "BBLog.h"
#import "ClassicXPC.h"

static const double kPollSeconds = 1.5;
static const double kOpenTimeoutSeconds = 8;
// Lets the audio channels settle first: the buds refuse extra channels in the first moments of a link
static const double kSettleSeconds = 0.8;
// The earbuds closed the channel: they are restarting the link (the hi-res switch does that). bluetoothd still calls it up for
// a while, and a channel asked for in that time is never answered and stays refused (911) until the next full reconnect
static const double kRestartSeconds = 5;

@implementation ControlLink {
    NSString *_address;
    NSArray<NSString *> *_services;
    ClassicSession *_session;
    L2CAPSocket *_socket;
    NSTimer *_timer;
    NSUUID *_device;
    uint8_t _channel;
    NSUInteger _failures;
    // Results of an attempt that was given up carry an older number and are ignored
    NSUInteger _attempt;
    BOOL _lookingUp;
    NSUInteger _unanswered;
    CFAbsoluteTime _linkedSince;
    CFAbsoluteTime _retryAfter;
}

- (instancetype)initWithAddress:(NSString *)address services:(NSArray<NSString *> *)services {
    if ((self = [super init])) {
        // bluetoothd only knows addresses with colons and answers any other form with an empty reply
        _address = [[address lowercaseString] stringByReplacingOccurrencesOfString:@"-" withString:@":"];
        _services = [services copy];
    }
    return self;
}

- (void)start {
    if (_timer) return;
    [self openSession];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:kPollSeconds repeats:YES block:^(NSTimer *timer) { [weakSelf poll]; }];
    _timer.tolerance = 0.3;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)openSession {
    __weak typeof(self) weakSelf = self;
    _session = [[ClassicSession alloc] initWithLabel:@"encore-control"];
    _session.rfcommClosedHandler = ^(uint8_t channel, int result) {
        typeof(self) self = weakSelf;
        if (self && self->_socket && channel == self->_channel) [self droppedByEarbuds:@"closed by the earbuds"];
    };
    _session.connectionLostHandler = ^(NSString *reason) {
        typeof(self) self = weakSelf;
        if (!self || !self->_timer) return;
        [self dropWithReason:reason];
        // bluetoothd restarted: start over with a new session once it is back
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self || !self->_timer) return;
            [self->_session invalidate];
            [self openSession];
        });
    };
    [_session whenReady:^{ [weakSelf poll]; }];
}

- (void)stop {
    [_timer invalidate];
    _timer = nil;
    [self dropWithReason:nil];
    [_session invalidate];
    _session = nil;
    [self setState:ControlLinkStateAbsent];
}

- (void)reopen {
    [self dropWithReason:@"no answer"];
    _retryAfter = CFAbsoluteTimeGetCurrent() + 1;
}

- (void)setHeld:(BOOL)held {
    if (_held == held) return;
    _held = held;
    BBLog(held ? @"Control link: closed for the hand-over" : @"Control link: free to open again");
    if (held) {
        // Also gives up an attempt under way
        BOOL opening = _session.rfcommInFlight && !_socket;
        [self dropWithReason:nil];
        if (opening && _device) [_session closeRFCOMM:_device channel:_channel];
    } else {
        _linkedSince = 0;
        _failures = 0;
        _retryAfter = 0;
    }
}

- (BOOL)send:(NSData *)data {
    return _socket && [_socket send:data];
}

- (void)setState:(ControlLinkState)state {
    if (_state == state) return;
    _state = state;
    if (_stateHandler) _stateHandler(state);
}

- (void)poll {
    if (!_timer || _held || !_session.ready || _lookingUp) return;
    _lookingUp = YES;
    __weak typeof(self) weakSelf = self;
    ClassicSession *session = _session;
    [session lookupRecordForAddress:_address completion:^(ClassicDeviceRecord *record) {
        typeof(self) self = weakSelf;
        if (!self) return;
        self->_lookingUp = NO;
        if (!self->_timer || self->_held || session != self->_session) return;
        // No answer says nothing about the link
        if (record) {
            self->_unanswered = 0;
            [self followRecord:record];
        } else if (++self->_unanswered == 3) {
            BBLog(@"Control link: Bluetooth does not answer lookups of the earbuds");
        }
    }];
}

- (void)followRecord:(ClassicDeviceRecord *)record {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (!record.device || record.linkState != 2) {
        _linkedSince = 0;
        _failures = 0;
        _retryAfter = 0;
        if (_socket || _state != ControlLinkStateAbsent) [self dropWithReason:_socket ? @"Bluetooth link gone" : nil];
        [self setState:ControlLinkStateAbsent];
        return;
    }
    if (_linkedSince == 0) _linkedSince = now;
    if (_socket || _session.rfcommInFlight || now < _retryAfter) return;
    if (_state == ControlLinkStateAbsent) {
        BBLog(@"Earbuds connected; services: %@", record.rfcommServicesDescription);
        [self setState:ControlLinkStateOpening];
    }
    if (now - _linkedSince < kSettleSeconds) return;

    uint8_t channel = 0;
    // A refused service gives way to the next one
    for (NSUInteger i = 0; i < _services.count && !channel; i++) {
        channel = [record rfcommChannelForServiceUUID:_services[(i + _failures) % _services.count]];
    }
    if (!channel) {
        [self failedWithReason:[NSString stringWithFormat:@"no control service listed (%@)", record.rfcommServicesDescription]];
        return;
    }
    [self openChannel:channel device:record.device];
}

- (void)openChannel:(uint8_t)channel device:(NSUUID *)device {
    NSUInteger attempt = ++_attempt;
    _channel = channel;
    _device = device;
    // Holds off the next poll until this attempt is answered or timed out
    _retryAfter = CFAbsoluteTimeGetCurrent() + kOpenTimeoutSeconds + 1;
    __weak typeof(self) weakSelf = self;
    ClassicSession *session = _session;
    BBLog(@"Control link: opening RFCOMM channel %u", channel);
    [session openRFCOMM:device channel:channel handler:^(int result, uint16_t mtu, uint16_t service16, int fd) {
        typeof(self) self = weakSelf;
        if (!self || attempt != self->_attempt || !self->_timer) {
            if (fd >= 0) close(fd);
            [session closeRFCOMM:device channel:channel];
            return;
        }
        if (result != 0 || fd < 0) {
            if (fd >= 0) close(fd);
            self->_attempt++;
            [self failedWithReason:[NSString stringWithFormat:@"channel %u refused (result %d)", channel, result]];
            return;
        }
        [self openedWithFD:fd mtu:mtu];
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kOpenTimeoutSeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) self = weakSelf;
        if (!self || attempt != self->_attempt || self->_socket) return;
        self->_attempt++;
        [session closeRFCOMM:device channel:channel];
        [self failedWithReason:[NSString stringWithFormat:@"channel %u did not open in time", channel]];
    });
}

- (void)openedWithFD:(int)fd mtu:(uint16_t)mtu {
    _failures = 0;
    _retryAfter = 0;
    __weak typeof(self) weakSelf = self;
    L2CAPSocket *socket = [[L2CAPSocket alloc] initWithFD:fd outMTU:mtu];
    __weak L2CAPSocket *weakSocket = socket;
    socket.packetHandler = ^(NSData *packet) {
        typeof(self) self = weakSelf;
        if (self && self->_socket == weakSocket && self->_dataHandler) self->_dataHandler(packet);
    };
    socket.closedHandler = ^{
        typeof(self) self = weakSelf;
        if (self && weakSocket && self->_socket == weakSocket) [self droppedByEarbuds:@"socket closed"];
    };
    _socket = socket;
    BBLog(@"Control link open on RFCOMM channel %u (MTU %u)", _channel, mtu);
    // Told again after a hold, which leaves the state at open: this is a new channel
    if (_state == ControlLinkStateOpen && _stateHandler) _stateHandler(_state);
    else [self setState:ControlLinkStateOpen];
}

- (void)failedWithReason:(NSString *)reason {
    _failures++;
    double wait = MIN(20, 1.5 * (double)_failures);
    _retryAfter = CFAbsoluteTimeGetCurrent() + wait;
    if (_failures <= 5) BBLog(@"Control link: %@, next try in %.0f s", reason, wait);
    if (_failures >= 3) [self setState:ControlLinkStateUnavailable];
}

- (void)droppedByEarbuds:(NSString *)reason {
    [self dropWithReason:reason];
    _retryAfter = CFAbsoluteTimeGetCurrent() + kRestartSeconds;
}

- (void)dropWithReason:(nullable NSString *)reason {
    _attempt++;
    L2CAPSocket *socket = _socket;
    _socket = nil;
    if (!socket) return;
    if (reason) BBLog(@"Control link dropped: %@", reason);
    socket.packetHandler = nil;
    socket.closedHandler = nil;
    [socket close];
    if (_device) [_session closeRFCOMM:_device channel:_channel];
    _retryAfter = CFAbsoluteTimeGetCurrent() + 1;
    if (_timer && !_held) [self setState:ControlLinkStateOpening];
}

@end
