#import <UIKit/UIKit.h>

@class WKWebView;

@interface TWINRootTabBarController : UITabBarController
- (void)showMiniPlayerWithWebView:(WKWebView *)webView channelName:(NSString *)channelName channelLogin:(NSString *)channelLogin;
@end
