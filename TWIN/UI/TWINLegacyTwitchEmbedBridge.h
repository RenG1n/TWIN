#import <WebKit/WebKit.h>

/// Owns the weak script-message forwarding bridge for the optional Twitch Embed.
@interface TWINLegacyTwitchEmbedBridge : NSObject
- (void)attachToWebView:(WKWebView *)webView delegate:(id<WKScriptMessageHandler>)delegate;
- (void)detachFromWebView;
@end
