#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import "TWINPlaybackSource.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TWINEngineState) {
    TWINEngineStateIdle = 0,
    TWINEngineStatePreparing,
    TWINEngineStateReady,
    TWINEngineStateBuffering,
    TWINEngineStatePlaying,
    TWINEngineStatePaused,
    TWINEngineStateEnded,
    TWINEngineStateFailed
};

@class TWINEngine;
@protocol TWINEngineDelegate <NSObject>
- (void)twinEngine:(TWINEngine *)engine didChangeState:(TWINEngineState)state;
- (void)twinEngine:(TWINEngine *)engine didFailWithError:(NSError *)error;
@end

@interface TWINEngine : NSObject
@property (nonatomic, weak, nullable) id<TWINEngineDelegate> delegate;
@property (nonatomic, strong, readonly, nullable) AVPlayer *player;
@property (nonatomic, copy, readonly, nullable) NSURL *sourceURL;
@property (nonatomic, assign, readonly) TWINEngineState state;
@property (nonatomic, assign, readonly, getter=isPlaybackRequested) BOOL playbackRequested;
@property (nonatomic, assign, readonly) NSTimeInterval duration;
@property (nonatomic, assign, readonly) NSTimeInterval currentTime;
@property (nonatomic, assign, readonly, getter=isLive) BOOL live;
@property (nonatomic, assign, readonly) float preferredPeakBitRate;
@property (nonatomic, copy, readonly) NSString *nowPlayingTitle;

// Source routing accepts only a validated, authorized non-Twitch HLS source.
- (BOOL)loadSource:(TWINPlaybackSource *)source error:(NSError * _Nullable * _Nullable)error;
// Low-level compatibility entry point; URL and Twitch-host guards remain enforced.
- (BOOL)loadHLSURL:(NSURL *)URL error:(NSError * _Nullable * _Nullable)error;
- (BOOL)retryCurrentStream:(NSError * _Nullable * _Nullable)error;
- (void)setNowPlayingTitle:(NSString *)title;
- (void)play;
- (void)pause;
- (void)stop;
- (void)seekToTime:(NSTimeInterval)seconds completion:(void (^)(BOOL finished))completion;
- (BOOL)setPreferredPeakBitRate:(float)bitRate error:(NSError * _Nullable * _Nullable)error;
@end

NS_ASSUME_NONNULL_END
