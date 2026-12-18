#import <UIKit/UIKit.h>
@class WKWebView;
@class WKNavigation;

@interface TWINPlayerViewController : UIViewController
@property (nonatomic, copy) NSString *channelName;
@property (nonatomic, copy) NSString *channelLogin;
- (void)adoptWebView:(WKWebView *)webView navigation:(WKNavigation *)navigation generation:(NSUInteger)generation videoID:(NSString *)videoID;
@end
