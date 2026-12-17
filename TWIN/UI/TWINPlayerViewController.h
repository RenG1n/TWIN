#import <UIKit/UIKit.h>
@class WKWebView;

@interface TWINPlayerViewController : UIViewController
@property (nonatomic, copy) NSString *channelName;
@property (nonatomic, copy) NSString *channelLogin;
- (void)adoptWebView:(WKWebView *)webView;
@end
