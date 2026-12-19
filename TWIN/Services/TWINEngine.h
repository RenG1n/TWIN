#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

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
@property (nonatomic, assign, readonly) TWINEngineState state;
@property (nonatomic, assign, readonly) NSTimeInterval duration;
@property (nonatomic, assign, readonly) NSTimeInterval currentTime;

// The caller is responsible for ensuring that the HLS URL is authorized for playback.
- (BOOL)loadHLSURL:(NSURL *)URL error:(NSError * _Nullable * _Nullable)error;
- (void)play;
- (void)pause;
- (void)stop;
- (void)seekToTime:(NSTimeInterval)seconds completion:(void (^)(BOOL finished))completion;
@end

NS_ASSUME_NONNULL_END
