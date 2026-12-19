#import <UIKit/UIKit.h>

@class WKWebView;
@class WKNavigation;
@class TWINEngine;

@interface TWINRootTabBarController : UITabBarController
- (void)showMiniPlayerWithEngine:(TWINEngine *)engine title:(NSString *)title;
- (void)showMiniPlayerWithWebView:(WKWebView *)webView navigation:(WKNavigation *)navigation generation:(NSUInteger)generation videoID:(NSString *)videoID channelName:(NSString *)channelName channelLogin:(NSString *)channelLogin;
@end
