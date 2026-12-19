#import "TWINLegacyTwitchEmbedNavigationPolicy.h"

@implementation TWINLegacyTwitchEmbedNavigationPolicy

+ (WKNavigationActionPolicy)policyForNavigationAction:(WKNavigationAction *)action
                             allowingInitialHTMLLoad:(BOOL)allowingInitialHTMLLoad
                              consumedInitialHTMLLoad:(BOOL *)consumedInitialHTMLLoad {
    NSURL *destinationURL = action.request.URL;
    NSString *scheme = destinationURL.scheme.lowercaseString;
    BOOL allowed = [scheme isEqualToString:@"https"];
    WKFrameInfo *targetFrame = action.targetFrame;
    BOOL isMainFrame = targetFrame && targetFrame.isMainFrame;
    BOOL isInitialHTMLNavigation = allowingInitialHTMLLoad &&
        isMainFrame && action.navigationType == WKNavigationTypeOther;
    if (consumedInitialHTMLLoad) *consumedInitialHTMLLoad = isInitialHTMLNavigation;

    if (!targetFrame || isMainFrame) {
        // Keep top-level navigation on the HTTPS GitHub Pages wrapper.
        // Twitch's player remains inside its HTTPS subframe.
        BOOL isLocalWrapper = [scheme isEqualToString:@"https"] &&
            [destinationURL.host.lowercaseString isEqualToString:@"reng1n.github.io"];
        BOOL isSyntheticInitialLoad = isInitialHTMLNavigation &&
            (scheme.length == 0 || [scheme isEqualToString:@"about"]);
        allowed = isLocalWrapper || isSyntheticInitialLoad;
    }
    return allowed ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel;
}

@end
