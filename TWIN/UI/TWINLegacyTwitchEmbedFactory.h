#import <WebKit/WebKit.h>

/// Creates the optional legacy Twitch Embed web view.
/// This factory is called only when the user explicitly enables the legacy mode.
@interface TWINLegacyTwitchEmbedFactory : NSObject
+ (WKWebView *)newEmbedViewWithFrame:(CGRect)frame;
@end
