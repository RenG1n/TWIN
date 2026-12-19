#import "TWINLegacyTwitchEmbedFactory.h"

@implementation TWINLegacyTwitchEmbedFactory

+ (WKWebView *)newEmbedViewWithFrame:(CGRect)frame {
    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    WKUserContentController *userContentController = [[WKUserContentController alloc] init];
    configuration.userContentController = userContentController;
    configuration.allowsInlineMediaPlayback = YES;
    configuration.allowsAirPlayForMediaPlayback = YES;
    configuration.allowsPictureInPictureMediaPlayback = YES;
    configuration.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
    return [[WKWebView alloc] initWithFrame:frame configuration:configuration];
}

@end
