#import "TWINEngineVideoView.h"

@implementation TWINEngineVideoView
+ (Class)layerClass { return [AVPlayerLayer class]; }
- (AVPlayerLayer *)playerLayer { return (AVPlayerLayer *)self.layer; }
- (AVPlayer *)player { return self.playerLayer.player; }
- (void)setPlayer:(AVPlayer *)player {
    self.playerLayer.videoGravity = AVLayerVideoGravityResizeAspect;
    self.playerLayer.player = player;
}
@end
