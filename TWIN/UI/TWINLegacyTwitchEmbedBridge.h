#import <WebKit/WebKit.h>

/// Owns the weak script-message forwarding bridge for the optional Twitch Embed.
@interface TWINLegacyTwitchEmbedBridge : NSObject
+ (BOOL)readEventFromScriptMessage:(WKScriptMessage *)message
                 currentGeneration:(NSUInteger)currentGeneration
                         eventName:(NSString * __autoreleasing *)eventName
                           payload:(NSDictionary * __autoreleasing *)payload;
- (void)attachToWebView:(WKWebView *)webView delegate:(id<WKScriptMessageHandler>)delegate;
- (void)detachFromWebView;
@end
