#import "TWINEngine.h"

static NSString * const TWINEngineErrorDomain = @"com.rengin.twin.engine";
static void *TWINItemStatusContext = &TWINItemStatusContext;
static void *TWINPlayerTimeControlContext = &TWINPlayerTimeControlContext;

@interface TWINEngine ()
@property (nonatomic, strong, readwrite) AVPlayer *player;
@property (nonatomic, strong) AVPlayerItem *item;
@property (nonatomic, assign, readwrite) TWINEngineState state;
@property (nonatomic, assign) BOOL observingItemStatus;
@property (nonatomic, assign) BOOL observingTimeControl;
@property (nonatomic, strong) NSMutableArray *notificationObservers;
@end

@implementation TWINEngine

- (instancetype)init {
    self = [super init];
    if (self) { _state = TWINEngineStateIdle; _notificationObservers = [NSMutableArray array]; }
    return self;
}

- (BOOL)loadHLSURL:(NSURL *)URL error:(NSError **)error {
    NSString *scheme = URL.scheme.lowercaseString;
    BOOL validURL = [URL isKindOfClass:[NSURL class]] &&
        ([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"]) &&
        URL.host.length > 0;
    if (!validURL) {
        if (error) *error = [NSError errorWithDomain:TWINEngineErrorDomain code:1
            userInfo:@{NSLocalizedDescriptionKey: @"Источник должен быть корректным HTTP(S) URL."}];
        return NO;
    }

    [self stop];
    [self setStateAndNotify:TWINEngineStatePreparing];

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:URL
        options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @NO}];
    AVPlayerItem *newItem = [AVPlayerItem playerItemWithAsset:asset];
    self.item = newItem;
    self.player = [AVPlayer playerWithPlayerItem:newItem];
    self.player.actionAtItemEnd = AVPlayerActionAtItemEndPause;
    self.player.automaticallyWaitsToMinimizeStalling = YES;

    [newItem addObserver:self forKeyPath:@"status"
        options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
        context:TWINItemStatusContext];
    self.observingItemStatus = YES;

    [self.player addObserver:self forKeyPath:@"timeControlStatus"
        options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
        context:TWINPlayerTimeControlContext];
    self.observingTimeControl = YES;

    __weak typeof(self) weakSelf = self;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];

    id ended = [center addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
        object:newItem queue:[NSOperationQueue mainQueue]
        usingBlock:^(__unused NSNotification *note) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf && strongSelf.item == newItem) {
                [strongSelf setStateAndNotify:TWINEngineStateEnded];
            }
        }];
    [self.notificationObservers addObject:ended];

    id failed = [center addObserverForName:AVPlayerItemFailedToPlayToEndTimeNotification
        object:newItem queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *note) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.item != newItem) return;
            NSError *failure = note.userInfo[AVPlayerItemFailedToPlayToEndTimeErrorKey];
            if (!failure) failure = newItem.error ?: [NSError errorWithDomain:TWINEngineErrorDomain
                code:3 userInfo:@{NSLocalizedDescriptionKey: @"Поток оборвался во время воспроизведения."}];
            [strongSelf failWithError:failure];
        }];
    [self.notificationObservers addObject:failed];

    id stalled = [center addObserverForName:AVPlayerItemPlaybackStalledNotification
        object:newItem queue:[NSOperationQueue mainQueue]
        usingBlock:^(__unused NSNotification *note) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.item != newItem ||
                strongSelf.state == TWINEngineStateFailed ||
                strongSelf.state == TWINEngineStateEnded) return;
            [strongSelf setStateAndNotify:TWINEngineStateBuffering];
        }];
    [self.notificationObservers addObject:stalled];
    return YES;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey,id> *)change
                       context:(void *)context {
    if (context == TWINItemStatusContext) {
        AVPlayerItem *observedItem = (AVPlayerItem *)object;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.item != observedItem) return;
            if (observedItem.status == AVPlayerItemStatusReadyToPlay) {
                if (self.state == TWINEngineStatePreparing) {
                    [self setStateAndNotify:TWINEngineStateReady];
                }
            } else if (observedItem.status == AVPlayerItemStatusFailed) {
                NSError *failure = observedItem.error ?: [NSError errorWithDomain:TWINEngineErrorDomain
                    code:2 userInfo:@{NSLocalizedDescriptionKey: @"Не удалось подготовить видеопоток."}];
                [self failWithError:failure];
            }
        });
        return;
    }

    if (context == TWINPlayerTimeControlContext) {
        AVPlayer *observedPlayer = (AVPlayer *)object;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.player != observedPlayer || self.state == TWINEngineStateFailed ||
                self.state == TWINEngineStateEnded) return;
            switch (observedPlayer.timeControlStatus) {
                case AVPlayerTimeControlStatusPlaying:
                    [self setStateAndNotify:TWINEngineStatePlaying];
                    break;
                case AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate:
                    [self setStateAndNotify:TWINEngineStateBuffering];
                    break;
                case AVPlayerTimeControlStatusPaused:
                    if (self.state != TWINEngineStatePreparing &&
                        self.state != TWINEngineStateReady) {
                        [self setStateAndNotify:TWINEngineStatePaused];
                    }
                    break;
            }
        });
        return;
    }

    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)play {
    if (!self.player || self.state == TWINEngineStateFailed) return;
    if (self.state == TWINEngineStateEnded) {
        [self seekToTime:0 completion:^(BOOL finished) {
            if (finished) [self.player play];
        }];
        return;
    }
    [self.player play];
}

- (void)pause {
    [self.player pause];
}

- (void)stop {
    AVPlayer *oldPlayer = self.player;
    AVPlayerItem *oldItem = self.item;
    if (oldPlayer) [oldPlayer pause];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    for (id observer in self.notificationObservers) {
        [center removeObserver:observer];
    }
    [self.notificationObservers removeAllObjects];
    if (self.observingTimeControl && oldPlayer) {
        @try { [oldPlayer removeObserver:self forKeyPath:@"timeControlStatus" context:TWINPlayerTimeControlContext]; }
        @catch (__unused NSException *exception) {}
    }
    if (self.observingItemStatus && oldItem) {
        @try { [oldItem removeObserver:self forKeyPath:@"status" context:TWINItemStatusContext]; }
        @catch (__unused NSException *exception) {}
    }
    self.observingTimeControl = NO;
    self.observingItemStatus = NO;
    self.player = nil;
    self.item = nil;
    [self setStateAndNotify:TWINEngineStateIdle];
}

- (void)seekToTime:(NSTimeInterval)seconds completion:(void (^)(BOOL))completion {
    if (!self.player || !isfinite(seconds) || seconds < 0) {
        if (completion) completion(NO);
        return;
    }
    NSTimeInterval safeSeconds = seconds;
    if (self.duration > 0) safeSeconds = MIN(safeSeconds, self.duration);
    CMTime target = CMTimeMakeWithSeconds(safeSeconds, NSEC_PER_SEC);
    [self.player seekToTime:target toleranceBefore:kCMTimeZero
        toleranceAfter:kCMTimeZero completionHandler:completion];
}

- (NSTimeInterval)duration {
    CMTime time = self.item.duration;
    return CMTIME_IS_NUMERIC(time) ? CMTimeGetSeconds(time) : 0;
}

- (NSTimeInterval)currentTime {
    CMTime time = self.player.currentTime;
    return CMTIME_IS_NUMERIC(time) ? CMTimeGetSeconds(time) : 0;
}

- (void)setStateAndNotify:(TWINEngineState)newState {
    if (_state == newState) return;
    _state = newState;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.delegate twinEngine:self didChangeState:newState];
    });
}

- (void)failWithError:(NSError *)error {
    [self setStateAndNotify:TWINEngineStateFailed];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.delegate twinEngine:self didFailWithError:error];
    });
}

- (void)dealloc {
    [self stop];
}

@end
