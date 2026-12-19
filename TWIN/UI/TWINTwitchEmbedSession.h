#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>

@class TWINTwitchEmbedSession;

@protocol TWINTwitchEmbedSessionDelegate <NSObject>
- (void)twitchEmbedSessionDidStartNavigation:(TWINTwitchEmbedSession *)session;
- (void)twitchEmbedSessionDidFinishNavigation:(TWINTwitchEmbedSession *)session;
- (void)twitchEmbedSession:(TWINTwitchEmbedSession *)session didFailProvisionalNavigationWithError:(NSError *)error;
- (void)twitchEmbedSession:(TWINTwitchEmbedSession *)session didFailNavigationWithError:(NSError *)error;
- (void)twitchEmbedSessionWebContentProcessDidTerminate:(TWINTwitchEmbedSession *)session;
@end

/// Owns the optional Twitch Embed WebKit navigation lifecycle. It does not own player UI or playback commands.
@interface TWINTwitchEmbedSession : NSObject <WKNavigationDelegate, WKUIDelegate>
@property (nonatomic, weak, readonly) WKWebView *webView;
@property (nonatomic, strong, readonly) WKNavigation *activeNavigation;
@property (nonatomic, weak) id<TWINTwitchEmbedSessionDelegate> delegate;
- (instancetype)initWithWebView:(WKWebView *)webView delegate:(id<TWINTwitchEmbedSessionDelegate>)delegate;
- (void)loadRequest:(NSURLRequest *)request;
- (void)adoptNavigation:(WKNavigation *)navigation;
- (BOOL)isCurrentNavigation:(WKNavigation *)navigation webView:(WKWebView *)webView;
- (void)detach;
@end
