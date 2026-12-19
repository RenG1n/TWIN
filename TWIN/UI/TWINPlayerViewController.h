#import <UIKit/UIKit.h>
@class WKWebView;
@class WKNavigation;

@interface TWINPlayerViewController : UIViewController
@property (nonatomic, copy) NSString *channelName;
@property (nonatomic, copy) NSString *channelLogin;
- (BOOL)configureForAuthorizedHLSURL:(NSURL *)URL title:(NSString *)title error:(NSError **)error;
- (void)adoptWebView:(WKWebView *)webView navigation:(WKNavigation *)navigation generation:(NSUInteger)generation videoID:(NSString *)videoID;
@end
