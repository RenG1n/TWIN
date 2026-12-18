#import <UIKit/UIKit.h>

@class WKWebView;
@class WKNavigation;

@interface TWINRootTabBarController : UITabBarController
- (void)showMiniPlayerWithWebView:(WKWebView *)webView navigation:(WKNavigation *)navigation channelName:(NSString *)channelName channelLogin:(NSString *)channelLogin;
@end
