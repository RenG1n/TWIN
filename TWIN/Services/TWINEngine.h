#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TWINEngineState) {
    TWINEngineStateIdle = 0,
    TWINEngineStatePreparing,
    TWINEngineStateReady,
    TWINEngineStatePlaying,
    TWINEngineStatePaused,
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
- (BOOL)loadAuthorizedHLSURL:(NSURL *)URL error:(NSError * _Nullable * _Nullable)error;
- (void)play;
- (void)pause;
- (void)stop;
- (void)seekToTime:(NSTimeInterval)seconds completion:(void (^)(BOOL finished))completion;
@end

NS_ASSUME_NONNULL_END
