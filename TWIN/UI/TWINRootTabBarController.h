#import <UIKit/UIKit.h>

@class WKWebView;
@class WKNavigation;

@interface TWINRootTabBarController : UITabBarController
- (void)showMiniPlayerWithWebView:(WKWebView *)webView navigation:(WKNavigation *)navigation generation:(NSUInteger)generation videoID:(NSString *)videoID channelName:(NSString *)channelName channelLogin:(NSString *)channelLogin;
@end
