#import "TWINEngine.h"
#import <float.h>
#import <math.h>
#import <MediaPlayer/MediaPlayer.h>

static NSString * const TWINEngineErrorDomain = @"com.rengin.twin.engine";
static void *TWINItemStatusContext = &TWINItemStatusContext;
static void *TWINPlayerTimeControlContext = &TWINPlayerTimeControlContext;
static const NSTimeInterval TWINEngineBufferingTimeout = 30.0;
static const NSUInteger TWINEngineMaximumAutomaticRecoveryAttempts = 2;

// Twitch video must stay inside the official Embed player. Reject known Twitch
// media/CDN hosts at the native engine boundary so future callers cannot
// accidentally route Twitch streams through AVPlayer.
static BOOL TWINEngineIsTwitchMediaHost(NSString *host) {
    NSString *normalizedHost = [[host lowercaseString] stringByTrimmingCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"."]];
    NSArray<NSString *> *blockedDomains = @[@"twitch.tv", @"ttvnw.net", @"twitchcdn.net"];
    for (NSString *domain in blockedDomains) {
        if ([normalizedHost isEqualToString:domain]) return YES;
        NSString *suffix = [@"." stringByAppendingString:domain];
        if ([normalizedHost hasSuffix:suffix]) return YES;
    }
    return NO;
}

@interface TWINEngine ()
@property (nonatomic, strong, readwrite) AVPlayer *player;
@property (nonatomic, strong) AVPlayerItem *item;
@property (nonatomic, copy, readwrite, nullable) NSURL *sourceURL;
@property (nonatomic, assign, readwrite) TWINEngineState state;
@property (nonatomic, assign) BOOL observingItemStatus;
@property (nonatomic, assign) BOOL observingTimeControl;
@property (nonatomic, strong) NSMutableArray *notificationObservers;
@property (nonatomic, assign) BOOL audioSessionActivated;
@property (nonatomic, assign) BOOL resumeAfterInterruption;
@property (nonatomic, assign) NSUInteger bufferingGeneration;
@property (nonatomic, assign) BOOL bufferingTimeoutScheduled;
@property (nonatomic, assign) NSUInteger automaticRecoveryAttempts;
@property (nonatomic, assign) NSUInteger recoveryStabilityGeneration;
@property (nonatomic, assign) NSUInteger stateNotificationGeneration;
@property (nonatomic, assign) NSUInteger playbackIntentGeneration;
@property (nonatomic, assign, readwrite, getter=isPlaybackRequested) BOOL playbackRequested;
@property (nonatomic, assign) BOOL resumeAfterAutomaticRecovery;
@property (nonatomic, assign) NSTimeInterval recoveryResumeTime;
@property (nonatomic, copy, readwrite) NSString *nowPlayingTitle;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *remoteCommandRegistrations;
@property (nonatomic, strong, nullable) id periodicTimeObserver;
@property (nonatomic, copy, nullable) NSDictionary *previousNowPlayingInfo;
@property (nonatomic, assign) BOOL remoteCommandsInstalled;
- (void)installRemoteControls;
- (void)removeRemoteControls;
- (void)updateNowPlayingInfo;
- (void)startNowPlayingTimeObserver;
- (void)attemptAutomaticRecoveryForItem:(AVPlayerItem *)item error:(NSError *)error;
- (void)scheduleRecoveryBudgetResetForItem:(AVPlayerItem *)item;
- (void)cancelRecoveryBudgetReset;
- (BOOL)isCurrentStateNotificationGeneration:(NSUInteger)generation expectedState:(TWINEngineState)expectedState;
- (void)registerRemoteCommand:(MPRemoteCommand *)command handler:(MPRemoteCommandHandlerStatus (^)(MPRemoteCommandEvent *event))handler;
@end

@implementation TWINEngine

- (instancetype)init {
    self = [super init];
    if (self) {
        _state = TWINEngineStateIdle;
        _notificationObservers = [NSMutableArray array];
        _remoteCommandRegistrations = [NSMutableArray array];
        _nowPlayingTitle = @"TWIN";
    }
    return self;
}

- (BOOL)loadSource:(TWINPlaybackSource *)source error:(NSError **)error {
    if (!source || !source.nativeMediaSource || !source.URL) {
        if (error) *error = [NSError errorWithDomain:TWINEngineErrorDomain code:9
            userInfo:@{NSLocalizedDescriptionKey:
                @"AVPlayer принимает только явно разрешённый HLS-источник. Twitch использует официальный Embed-плеер."}];
        return NO;
    }
    return [self loadHLSURL:source.URL error:error];
}

- (BOOL)loadHLSURL:(NSURL *)URL error:(NSError **)error {
    NSString *scheme = [URL.scheme lowercaseString];
    BOOL validURL = URL != nil &&
        ([scheme isEqualToString:@"https"]) &&
        URL.host.length > 0 && URL.user.length == 0 && URL.password.length == 0;
    if (!validURL) {
        if (error) *error = [NSError errorWithDomain:TWINEngineErrorDomain code:1
            userInfo:@{NSLocalizedDescriptionKey: @"Источник должен быть корректным HTTPS URL."}];
        return NO;
    }
    if (TWINEngineIsTwitchMediaHost(URL.host)) {
        if (error) *error = [NSError errorWithDomain:TWINEngineErrorDomain code:8
            userInfo:@{NSLocalizedDescriptionKey:
                @"Для видео Twitch требуется официальный Embed-плеер. AVPlayer принимает только разрешённые сторонние HLS-источники."}];
        return NO;
    }

    float requestedPeakBitRate = self.item ? self.item.preferredPeakBitRate : 0.0f;
    BOOL isSameSource = self.sourceURL && [self.sourceURL isEqual:URL];
    NSUInteger recoveryAttempts = isSameSource ? self.automaticRecoveryAttempts : 0;
    BOOL shouldResumeAfterRecovery = isSameSource && self.resumeAfterAutomaticRecovery;
    NSTimeInterval recoveryResumeTime = isSameSource ? self.recoveryResumeTime : 0.0;
    [self stop];
    self.automaticRecoveryAttempts = recoveryAttempts;
    self.resumeAfterAutomaticRecovery = shouldResumeAfterRecovery;
    self.recoveryResumeTime = recoveryResumeTime;
    self.playbackRequested = shouldResumeAfterRecovery;
    self.sourceURL = [URL copy];
    [self setStateAndNotify:TWINEngineStatePreparing];

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:URL
        options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @NO}];
    AVPlayerItem *newItem = [AVPlayerItem playerItemWithAsset:asset];
    newItem.preferredPeakBitRate = requestedPeakBitRate;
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
                strongSelf.playbackRequested = NO;
                [strongSelf cancelBufferingTimeout];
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
            [strongSelf cancelBufferingTimeout];
            [strongSelf attemptAutomaticRecoveryForItem:newItem error:failure];
        }];
    [self.notificationObservers addObject:failed];

    id stalled = [center addObserverForName:AVPlayerItemPlaybackStalledNotification
        object:newItem queue:[NSOperationQueue mainQueue]
        usingBlock:^(__unused NSNotification *note) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.item != newItem || !strongSelf.playbackRequested ||
                strongSelf.state == TWINEngineStateFailed ||
                strongSelf.state == TWINEngineStateEnded ||
                strongSelf.state == TWINEngineStatePaused ||
                (strongSelf.state != TWINEngineStatePlaying &&
                 strongSelf.state != TWINEngineStateBuffering)) return;
            [strongSelf setStateAndNotify:TWINEngineStateBuffering];
            [strongSelf scheduleBufferingTimeoutForItem:newItem];
        }];
    [self.notificationObservers addObject:stalled];

    AVAudioSession *audioSession = [AVAudioSession sharedInstance];
    id interruption = [center addObserverForName:AVAudioSessionInterruptionNotification
        object:audioSession queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *note) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.item != newItem) return;
            NSDictionary *info = note.userInfo ?: @{};
            AVAudioSessionInterruptionType type = [info[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
            if (type == AVAudioSessionInterruptionTypeBegan) {
                // iOS deactivates the session during an interruption; force play to reactivate it.
                strongSelf.audioSessionActivated = NO;
                BOOL shouldResume = strongSelf.playbackRequested;
                [strongSelf pause];
                // Preserve automatic resume only for the interruption itself.
                // A later explicit user pause clears this intent.
                strongSelf.resumeAfterInterruption = shouldResume;
            } else if (type == AVAudioSessionInterruptionTypeEnded) {
                AVAudioSessionInterruptionOptions options =
                    [info[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue];
                BOOL shouldResume = strongSelf.resumeAfterInterruption &&
                    (options & AVAudioSessionInterruptionOptionShouldResume) != 0;
                strongSelf.resumeAfterInterruption = NO;
                if (shouldResume) [strongSelf play];
            }
        }];
    [self.notificationObservers addObject:interruption];

    id routeChange = [center addObserverForName:AVAudioSessionRouteChangeNotification
        object:audioSession queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *note) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.item != newItem) return;
            NSDictionary *info = note.userInfo ?: @{};
            AVAudioSessionRouteChangeReason reason = [info[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
            if (reason == AVAudioSessionRouteChangeReasonOldDeviceUnavailable) {
                [strongSelf pause];
            }
        }];
    [self.notificationObservers addObject:routeChange];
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
                    BOOL shouldResume = self.resumeAfterAutomaticRecovery;
                    NSTimeInterval resumeTime = self.recoveryResumeTime;
                    self.resumeAfterAutomaticRecovery = NO;
                    self.recoveryResumeTime = 0.0;
                    [self setStateAndNotify:TWINEngineStateReady];
                    if (shouldResume) {
                        if (resumeTime > 0.5) {
                            NSUInteger intentGeneration = self.playbackIntentGeneration;
                            [self seekToTime:resumeTime completion:^(__unused BOOL finished) {
                                if (self.item != observedItem ||
                                    self.playbackIntentGeneration != intentGeneration) return;
                                [self play];
                            }];
                        } else {
                            [self play];
                        }
                    }
                }
            } else if (observedItem.status == AVPlayerItemStatusFailed) {
                NSError *failure = observedItem.error ?: [NSError errorWithDomain:TWINEngineErrorDomain
                    code:2 userInfo:@{NSLocalizedDescriptionKey: @"Не удалось подготовить видеопоток."}];
                [self attemptAutomaticRecoveryForItem:observedItem error:failure];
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
                    // A queued AVPlayer status update can arrive after the user paused.
                    // User intent is authoritative; never let a stale Playing event
                    // restart the engine's visible state after an explicit pause.
                    if (!self.playbackRequested) {
                        [observedPlayer pause];
                        [self cancelBufferingTimeout];
                        [self cancelRecoveryBudgetReset];
                        break;
                    }
                    [self cancelBufferingTimeout];
                    [self scheduleRecoveryBudgetResetForItem:self.item];
                    self.resumeAfterAutomaticRecovery = NO;
                    [self setStateAndNotify:TWINEngineStatePlaying];
                    break;
                case AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate:
                    [self cancelRecoveryBudgetReset];
                    // Preparation and paused items may briefly report Waiting.
                    // Do not turn that into a network stall or an automatic retry
                    // until a user/system playback request is actually active.
                    if (!self.playbackRequested) {
                        [self cancelBufferingTimeout];
                        break;
                    }
                    [self setStateAndNotify:TWINEngineStateBuffering];
                    [self scheduleBufferingTimeoutForItem:self.item];
                    break;
                case AVPlayerTimeControlStatusPaused:
                    [self cancelBufferingTimeout];
                    [self cancelRecoveryBudgetReset];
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

- (void)cancelBufferingTimeout {
    self.bufferingGeneration += 1;
    self.bufferingTimeoutScheduled = NO;
}

- (void)cancelRecoveryBudgetReset {
    self.recoveryStabilityGeneration += 1;
}

- (void)scheduleRecoveryBudgetResetForItem:(AVPlayerItem *)item {
    if (!item) return;
    NSUInteger generation = ++self.recoveryStabilityGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.item != item ||
            strongSelf.recoveryStabilityGeneration != generation ||
            strongSelf.state != TWINEngineStatePlaying) return;
        // A recovery budget is reset only after a full minute of uninterrupted playback.
        strongSelf.automaticRecoveryAttempts = 0;
    });
}

- (void)scheduleBufferingTimeoutForItem:(AVPlayerItem *)item {
    if (!item || !self.playbackRequested || self.bufferingTimeoutScheduled) return;
    self.bufferingTimeoutScheduled = YES;
    NSUInteger generation = ++self.bufferingGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TWINEngineBufferingTimeout * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.item != item ||
            strongSelf.bufferingGeneration != generation ||
            strongSelf.state != TWINEngineStateBuffering ||
            !strongSelf.playbackRequested) return;
        strongSelf.bufferingTimeoutScheduled = NO;
        NSError *timeoutError = [NSError errorWithDomain:TWINEngineErrorDomain code:7
            userInfo:@{NSLocalizedDescriptionKey:
                @"Поток не восстановился после 30 секунд буферизации. Выполняем переподключение…"}];
        [strongSelf attemptAutomaticRecoveryForItem:item error:timeoutError];
    });
}

- (void)attemptAutomaticRecoveryForItem:(AVPlayerItem *)item error:(NSError *)error {
    if (!item || self.item != item ||
        self.state == TWINEngineStatePaused ||
        self.state == TWINEngineStateEnded ||
        self.state == TWINEngineStateFailed ||
        self.state == TWINEngineStateIdle) return;

    NSError *terminalError = error ?: [NSError errorWithDomain:TWINEngineErrorDomain code:3
        userInfo:@{NSLocalizedDescriptionKey: @"AVPlayer сообщил об ошибке воспроизведения."}];
    if (self.automaticRecoveryAttempts >= TWINEngineMaximumAutomaticRecoveryAttempts) {
        [self failWithError:terminalError];
        return;
    }

    NSURL *URL = [self.sourceURL copy];
    if (!URL) {
        [self failWithError:terminalError];
        return;
    }

    // Do not autoplay a source that failed before the user pressed Play.
    BOOL shouldResume = self.playbackRequested;
    NSUInteger nextAttempt = self.automaticRecoveryAttempts + 1;
    self.automaticRecoveryAttempts = nextAttempt;
    self.resumeAfterAutomaticRecovery = shouldResume;
    CMTime recoveryPosition = self.player.currentTime;
    CMTime itemDuration = item.duration;
    BOOL isLiveSource = !CMTIME_IS_NUMERIC(itemDuration) || CMTIME_IS_INDEFINITE(itemDuration);
    NSTimeInterval recoverySeconds = CMTIME_IS_NUMERIC(recoveryPosition)
        ? CMTimeGetSeconds(recoveryPosition) : 0.0;
    self.recoveryResumeTime = shouldResume && !isLiveSource &&
        isfinite(recoverySeconds) && recoverySeconds > 0.5 ? recoverySeconds : 0.0;

    NSError *reloadError = nil;
    if (![self loadHLSURL:URL error:&reloadError]) {
        self.automaticRecoveryAttempts = nextAttempt;
        self.resumeAfterAutomaticRecovery = NO;
        [self failWithError:reloadError ?: terminalError];
        return;
    }

    // loadHLSURL: preserves these flags for the same source while replacing the old item.
    self.automaticRecoveryAttempts = nextAttempt;
    self.resumeAfterAutomaticRecovery = shouldResume;
}

- (BOOL)retryCurrentStream:(NSError **)error {
    NSURL *URL = [self.sourceURL copy];
    if (!URL) {
        if (error) *error = [NSError errorWithDomain:TWINEngineErrorDomain code:6
            userInfo:@{NSLocalizedDescriptionKey: @"Нет сохранённого источника для повторной загрузки."}];
        return NO;
    }
    self.automaticRecoveryAttempts = 0;
    self.resumeAfterAutomaticRecovery = NO;
    self.recoveryResumeTime = 0.0;
    return [self loadHLSURL:URL error:error];
}

- (BOOL)activateAudioSessionWithError:(NSError **)error {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    if (![session setCategory:AVAudioSessionCategoryPlayback
                         mode:AVAudioSessionModeMoviePlayback
                      options:AVAudioSessionCategoryOptionAllowAirPlay
                        error:error]) {
        return NO;
    }
    if (![session setActive:YES error:error]) {
        return NO;
    }
    self.audioSessionActivated = YES;
    return YES;
}

- (void)play {
    if (!self.player || self.state == TWINEngineStateFailed) return;
    NSError *audioError = nil;
    if (!self.audioSessionActivated && ![self activateAudioSessionWithError:&audioError]) {
        NSError *reportedError = audioError ?: [NSError errorWithDomain:TWINEngineErrorDomain
            code:4 userInfo:@{NSLocalizedDescriptionKey: @"Не удалось активировать аудиосессию."}];
        [self failWithError:reportedError];
        return;
    }
    [self installRemoteControls];
    self.playbackRequested = YES;

    NSUInteger intentGeneration = ++self.playbackIntentGeneration;
    if (self.state == TWINEngineStateEnded) {
        AVPlayer *endedPlayer = self.player;
        AVPlayerItem *endedItem = self.item;
        __weak typeof(self) weakSelf = self;
        [self seekToTime:0 completion:^(BOOL finished) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !finished ||
                strongSelf.playbackIntentGeneration != intentGeneration ||
                strongSelf.player != endedPlayer || strongSelf.item != endedItem) return;
            [endedPlayer play];
        }];
        return;
    }
    [self.player play];
}

- (void)pause {
    self.playbackRequested = NO;
    self.playbackIntentGeneration += 1;
    self.resumeAfterAutomaticRecovery = NO;
    self.recoveryResumeTime = 0.0;
    self.resumeAfterInterruption = NO;
    [self cancelBufferingTimeout];
    [self.player pause];
    [self updateNowPlayingInfo];
}

- (void)stop {
    self.playbackRequested = NO;
    self.playbackIntentGeneration += 1;
    [self cancelBufferingTimeout];
    [self cancelRecoveryBudgetReset];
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
    self.resumeAfterInterruption = NO;
    self.automaticRecoveryAttempts = 0;
    self.resumeAfterAutomaticRecovery = NO;
    self.recoveryResumeTime = 0.0;
    if (self.periodicTimeObserver && oldPlayer) {
        [oldPlayer removeTimeObserver:self.periodicTimeObserver];
        self.periodicTimeObserver = nil;
    }
    [self removeRemoteControls];
    if (self.audioSessionActivated) {
        AVAudioSession *session = [AVAudioSession sharedInstance];
        [session setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
        self.audioSessionActivated = NO;
    }
    [self setStateAndNotify:TWINEngineStateIdle];
}

- (void)seekToTime:(NSTimeInterval)seconds completion:(void (^)(BOOL))completion {
    AVPlayer *targetPlayer = self.player;
    AVPlayerItem *targetItem = self.item;
    if (!targetPlayer || !targetItem || !isfinite(seconds) || seconds < 0) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); });
        }
        return;
    }

    NSTimeInterval safeSeconds = seconds;
    NSTimeInterval itemDuration = self.duration;
    if (itemDuration > 0 && isfinite(itemDuration)) {
        safeSeconds = MIN(safeSeconds, itemDuration);
    } else {
        NSArray<NSValue *> *ranges = targetItem.seekableTimeRanges;
        if (ranges.count == 0) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); });
            }
            return;
        }

        NSTimeInterval earliest = DBL_MAX;
        NSTimeInterval latest = 0.0;
        for (NSValue *value in ranges) {
            CMTimeRange range = value.CMTimeRangeValue;
            if (!CMTIME_IS_NUMERIC(range.start) || !CMTIME_IS_NUMERIC(range.duration)) continue;
            NSTimeInterval start = CMTimeGetSeconds(range.start);
            NSTimeInterval end = CMTimeGetSeconds(CMTimeRangeGetEnd(range));
            if (isfinite(start) && isfinite(end)) {
                earliest = MIN(earliest, start);
                latest = MAX(latest, end);
            }
        }
        if (earliest == DBL_MAX || latest <= earliest) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); });
            }
            return;
        }
        safeSeconds = MIN(MAX(safeSeconds, earliest), latest);
    }

    CMTime target = CMTimeMakeWithSeconds(safeSeconds, NSEC_PER_SEC);
    __weak typeof(self) weakSelf = self;
    [targetPlayer seekToTime:target toleranceBefore:kCMTimeZero
        toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) callbackSelf = weakSelf;
                    BOOL isCurrentItem = callbackSelf &&
                        callbackSelf.player == targetPlayer && callbackSelf.item == targetItem;
                    completion(finished && isCurrentItem);
                });
            }
        }];
}

- (NSTimeInterval)duration {
    CMTime time = self.item.duration;
    return CMTIME_IS_NUMERIC(time) ? CMTimeGetSeconds(time) : 0;
}

- (NSTimeInterval)currentTime {
    CMTime time = self.player.currentTime;
    return CMTIME_IS_NUMERIC(time) ? CMTimeGetSeconds(time) : 0;
}

- (BOOL)isLive {
    if (!self.item || self.item.status != AVPlayerItemStatusReadyToPlay) return NO;
    CMTime time = self.item.duration;
    return !CMTIME_IS_NUMERIC(time) || CMTIME_IS_INDEFINITE(time);
}

- (float)preferredPeakBitRate {
    return self.item ? self.item.preferredPeakBitRate : 0.0f;
}

- (BOOL)setPreferredPeakBitRate:(float)bitRate error:(NSError **)error {
    if (!self.item || !isfinite(bitRate) || bitRate < 0.0f) {
        if (error) *error = [NSError errorWithDomain:TWINEngineErrorDomain code:5
            userInfo:@{NSLocalizedDescriptionKey: @"Битрейт должен быть неотрицательным числом, а поток уже должен быть загружен."}];
        return NO;
    }
    self.item.preferredPeakBitRate = bitRate;
    return YES;
}

- (void)setNowPlayingTitle:(NSString *)title {
    _nowPlayingTitle = title.length > 0 ? [title copy] : @"TWIN";
    [self updateNowPlayingInfo];
}

- (void)registerRemoteCommand:(MPRemoteCommand *)command
                      handler:(MPRemoteCommandHandlerStatus (^)(MPRemoteCommandEvent *event))handler {
    if (!command || !handler) return;
    BOOL wasEnabled = command.enabled;
    id target = [command addTargetWithHandler:handler];
    [self.remoteCommandRegistrations addObject:@{
        @"command": command,
        @"target": target ?: [NSNull null],
        @"wasEnabled": @(wasEnabled)
    }];
    command.enabled = YES;
}

- (void)installRemoteControls {
    if (self.remoteCommandsInstalled) {
        [self updateNowPlayingInfo];
        return;
    }

    MPNowPlayingInfoCenter *infoCenter = [MPNowPlayingInfoCenter defaultCenter];
    self.previousNowPlayingInfo = [infoCenter.nowPlayingInfo copy];
    MPRemoteCommandCenter *center = [MPRemoteCommandCenter sharedCommandCenter];
    __weak typeof(self) weakSelf = self;

    [self registerRemoteCommand:center.playCommand handler:^(__unused MPRemoteCommandEvent *event) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.player) return MPRemoteCommandHandlerStatusNoSuchContent;
        [strongSelf play];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [self registerRemoteCommand:center.pauseCommand handler:^(__unused MPRemoteCommandEvent *event) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.player) return MPRemoteCommandHandlerStatusNoSuchContent;
        [strongSelf pause];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [self registerRemoteCommand:center.togglePlayPauseCommand handler:^(__unused MPRemoteCommandEvent *event) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.player) return MPRemoteCommandHandlerStatusNoSuchContent;
        // Toggle against the user's latest requested state, not an AVPlayer
        // time-control callback that may still be queued on the main thread.
        if (strongSelf.playbackRequested) {
            [strongSelf pause];
        } else {
            [strongSelf play];
        }
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [self registerRemoteCommand:center.stopCommand handler:^(__unused MPRemoteCommandEvent *event) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.player) return MPRemoteCommandHandlerStatusNoSuchContent;
        [strongSelf stop];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [self registerRemoteCommand:center.changePlaybackPositionCommand handler:^(MPRemoteCommandEvent *event) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.player || strongSelf.isLive ||
            ![event isKindOfClass:[MPChangePlaybackPositionCommandEvent class]]) {
            return MPRemoteCommandHandlerStatusCommandFailed;
        }
        MPChangePlaybackPositionCommandEvent *positionEvent = (MPChangePlaybackPositionCommandEvent *)event;
        [strongSelf seekToTime:positionEvent.positionTime completion:^(__unused BOOL finished) {
            [strongSelf updateNowPlayingInfo];
        }];
        return MPRemoteCommandHandlerStatusSuccess;
    }];

    self.remoteCommandsInstalled = YES;
    center.changePlaybackPositionCommand.enabled = !self.isLive;
    [self startNowPlayingTimeObserver];
    [self updateNowPlayingInfo];
}

- (void)removeRemoteControls {
    if (!self.remoteCommandsInstalled && self.remoteCommandRegistrations.count == 0) return;
    for (NSDictionary *entry in self.remoteCommandRegistrations) {
        MPRemoteCommand *command = entry[@"command"];
        id target = entry[@"target"];
        if (target && target != [NSNull null]) [command removeTarget:target];
        command.enabled = [entry[@"wasEnabled"] boolValue];
    }
    [self.remoteCommandRegistrations removeAllObjects];
    self.remoteCommandsInstalled = NO;
    MPNowPlayingInfoCenter *infoCenter = [MPNowPlayingInfoCenter defaultCenter];
    infoCenter.nowPlayingInfo = self.previousNowPlayingInfo;
    self.previousNowPlayingInfo = nil;
}

- (void)startNowPlayingTimeObserver {
    if (self.periodicTimeObserver || !self.player) return;
    AVPlayer *observedPlayer = self.player;
    __weak typeof(self) weakSelf = self;
    self.periodicTimeObserver = [observedPlayer addPeriodicTimeObserverForInterval:CMTimeMake(1, 1)
        queue:dispatch_get_main_queue()
        usingBlock:^(__unused CMTime time) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.player != observedPlayer) return;
            [strongSelf updateNowPlayingInfo];
        }];
}

- (void)updateNowPlayingInfo {
    if (!self.remoteCommandsInstalled) return;
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[MPMediaItemPropertyTitle] = self.nowPlayingTitle.length > 0 ? self.nowPlayingTitle : @"TWIN";
    info[MPMediaItemPropertyArtist] = @"TWIN";
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(MAX(0.0, self.currentTime));
    info[MPNowPlayingInfoPropertyPlaybackRate] = (self.state == TWINEngineStatePlaying) ? @1.0 : @0.0;
    info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = @1.0;
    info[MPNowPlayingInfoPropertyIsLiveStream] = @(self.isLive);
    if (!self.isLive && self.duration > 0.0 && isfinite(self.duration)) {
        info[MPMediaItemPropertyPlaybackDuration] = @(self.duration);
    }
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = info;
    [MPRemoteCommandCenter sharedCommandCenter].changePlaybackPositionCommand.enabled = !self.isLive;
}

- (BOOL)isCurrentStateNotificationGeneration:(NSUInteger)generation
                                  expectedState:(TWINEngineState)expectedState {
    @synchronized (self) {
        return self.stateNotificationGeneration == generation && _state == expectedState;
    }
}

- (void)setStateAndNotify:(TWINEngineState)newState {
    NSUInteger generation = 0;
    @synchronized (self) {
        if (_state == newState) return;
        _state = newState;
        generation = ++self.stateNotificationGeneration;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        // A newer state may have been produced before this callback reaches
        // the UI queue. Never let an old Buffering/Paused/Failed event replace it.
        if (![self isCurrentStateNotificationGeneration:generation expectedState:newState]) return;
        [self updateNowPlayingInfo];
        [self.delegate twinEngine:self didChangeState:newState];
    });
}

- (void)failWithError:(NSError *)error {
    // Drop the failed AVPlayer item, time observer, remote commands and audio session.
    // sourceURL is intentionally retained so Retry can build a fresh item.
    [self stop];
    [self setStateAndNotify:TWINEngineStateFailed];

    NSUInteger failureGeneration = 0;
    @synchronized (self) {
        failureGeneration = self.stateNotificationGeneration;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        // A manual retry or another state transition supersedes this failure.
        if (![self isCurrentStateNotificationGeneration:failureGeneration
                                         expectedState:TWINEngineStateFailed]) return;
        [self.delegate twinEngine:self didFailWithError:error];
    });
}

- (void)dealloc {
    [self stop];
}

@end
