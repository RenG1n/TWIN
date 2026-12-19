#import "TWINEngine.h"

static NSString * const TWINEngineErrorDomain = @"com.rengin.twin.engine";

@interface TWINEngine ()
@property (nonatomic, strong, readwrite) AVPlayer *player;
@property (nonatomic, strong) AVPlayerItem *item;
@property (nonatomic, assign, readwrite) TWINEngineState state;
@property (nonatomic, assign) BOOL observingStatus;
@end

@implementation TWINEngine

- (instancetype)init {
    self = [super init];
    if (self) {
        _state = TWINEngineStateIdle;
    }
    return self;
}

- (BOOL)loadAuthorizedHLSURL:(NSURL *)URL error:(NSError **)error {
    if (![URL isKindOfClass:[NSURL class]] ||
        !([URL.scheme.lowercaseString isEqualToString:@"https"] || [URL.scheme.lowercaseString isEqualToString:@"http"]) ||
        URL.host.length == 0) {
        if (error) *error = [NSError errorWithDomain:TWINEngineErrorDomain code:1 userInfo:@{NSLocalizedDescriptionKey: @"Источник должен быть корректным HTTP(S) URL."}];
        return NO;
    }

    [self stop];
    self.state = TWINEngineStatePreparing;
    [self notifyState];

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:URL options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @NO}];
    self.item = [AVPlayerItem playerItemWithAsset:asset];
    self.player = [AVPlayer playerWithPlayerItem:self.item];
    self.player.actionAtItemEnd = AVPlayerActionAtItemEndPause;
    [self.item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew context:nil];
    self.observingStatus = YES;
    return YES;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey,id> *)change context:(void *)context {
    if (object != self.item || ![keyPath isEqualToString:@"status"]) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.item.status == AVPlayerItemStatusReadyToPlay) {
            self.state = TWINEngineStateReady;
            [self notifyState];
        } else if (self.item.status == AVPlayerItemStatusFailed) {
            NSError *failure = self.item.error ?: [NSError errorWithDomain:TWINEngineErrorDomain code:2 userInfo:@{NSLocalizedDescriptionKey: @"Не удалось подготовить видеопоток."}];
            self.state = TWINEngineStateFailed;
            [self notifyState];
            [self.delegate twinEngine:self didFailWithError:failure];
        }
    });
}

- (void)play {
    if (!self.player || self.state == TWINEngineStateFailed) return;
    [self.player play];
    self.state = TWINEngineStatePlaying;
    [self notifyState];
}

- (void)pause {
    [self.player pause];
    if (self.player) {
        self.state = TWINEngineStatePaused;
        [self notifyState];
    }
}

- (void)stop {
    [self.player pause];
    if (self.observingStatus && self.item) {
        @try { [self.item removeObserver:self forKeyPath:@"status"]; } @catch (__unused NSException *exception) {}
    }
    self.observingStatus = NO;
    self.player = nil;
    self.item = nil;
    self.state = TWINEngineStateIdle;
}

- (void)seekToTime:(NSTimeInterval)seconds completion:(void (^)(BOOL))completion {
    if (!self.player || seconds < 0) {
        if (completion) completion(NO);
        return;
    }
    CMTime target = CMTimeMakeWithSeconds(seconds, NSEC_PER_SEC);
    [self.player seekToTime:target toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:completion];
}

- (NSTimeInterval)duration {
    CMTime time = self.item.duration;
    return CMTIME_IS_NUMERIC(time) ? CMTimeGetSeconds(time) : 0;
}

- (NSTimeInterval)currentTime {
    CMTime time = self.player.currentTime;
    return CMTIME_IS_NUMERIC(time) ? CMTimeGetSeconds(time) : 0;
}

- (void)notifyState {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.delegate twinEngine:self didChangeState:self.state];
    });
}

- (void)dealloc {
    [self stop];
}
@end
