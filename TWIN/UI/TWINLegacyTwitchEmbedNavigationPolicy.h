#import <WebKit/WebKit.h>

/// Pure navigation policy for the optional Twitch Embed WebView.
@interface TWINLegacyTwitchEmbedNavigationPolicy : NSObject
+ (WKNavigationActionPolicy)policyForNavigationAction:(WKNavigationAction *)action
                             allowingInitialHTMLLoad:(BOOL)allowingInitialHTMLLoad
                              consumedInitialHTMLLoad:(BOOL *)consumedInitialHTMLLoad;
@end
