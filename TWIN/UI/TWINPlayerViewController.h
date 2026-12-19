#import <UIKit/UIKit.h>
@class WKWebView;
@class WKNavigation;
@class TWINEngine;
@class TWINPlaybackSource;

@interface TWINPlayerViewController : UIViewController
@property (nonatomic, copy) NSString *channelName;
@property (nonatomic, copy) NSString *channelLogin;
- (BOOL)configureForPlaybackSource:(TWINPlaybackSource *)source error:(NSError **)error;
- (BOOL)configureForAuthorizedHLSURL:(NSURL *)URL title:(NSString *)title error:(NSError **)error;
- (void)adoptNativeEngine:(TWINEngine *)engine title:(NSString *)title;
- (void)adoptWebView:(WKWebView *)webView navigation:(WKNavigation *)navigation generation:(NSUInteger)generation videoID:(NSString *)videoID;
@end
