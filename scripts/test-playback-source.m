#import <Foundation/Foundation.h>
#import "../TWIN/Services/TWINPlaybackSource.h"

static void TWINAssert(BOOL condition, NSString *name, NSUInteger *failures) {
    if (condition) {
        NSLog(@"PASS: %@", name);
    } else {
        NSLog(@"FAIL: %@", name);
        (*failures)++;
    }
}

int main(void) {
    @autoreleasepool {
        NSUInteger failures = 0;
        NSError *error = nil;

        TWINPlaybackSource *channel = [TWINPlaybackSource twitchChannelWithLogin:@"  Ninja_123  "
            title:nil error:&error];
        TWINAssert(channel != nil, @"valid Twitch channel is accepted", &failures);
        TWINAssert(channel.type == TWINPlaybackSourceTypeTwitchChannel &&
                   [channel.channelLogin isEqualToString:@"ninja_123"] &&
                   [channel.title isEqualToString:@"@ninja_123"] &&
                   channel.isTwitchSource && !channel.nativeMediaSource,
                   @"channel source is normalized and routed as Twitch Embed", &failures);

        error = nil;
        TWINPlaybackSource *badChannel = [TWINPlaybackSource twitchChannelWithLogin:@"bad/login"
            title:nil error:&error];
        TWINAssert(badChannel == nil &&
                   [error.domain isEqualToString:TWINPlaybackSourceErrorDomain] &&
                   error.code == TWINPlaybackSourceErrorInvalidChannelLogin,
                   @"invalid Twitch login is rejected", &failures);

        error = nil;
        badChannel = [TWINPlaybackSource twitchChannelWithLogin:@"abcdefghijklmnopqrstuvwxyz"
            title:nil error:&error];
        TWINAssert(badChannel == nil && error.code == TWINPlaybackSourceErrorInvalidChannelLogin,
                   @"overlength Twitch login is rejected", &failures);

        error = nil;
        TWINPlaybackSource *vod = [TWINPlaybackSource twitchVideoWithID:@"v123456789"
            channelLogin:nil title:nil error:&error];
        TWINAssert(vod != nil && vod.type == TWINPlaybackSourceTypeTwitchVOD &&
                   [vod.videoID isEqualToString:@"123456789"] &&
                   vod.isTwitchSource && !vod.nativeMediaSource,
                   @"VOD IDs are normalized and routed as Twitch Embed", &failures);

        error = nil;
        TWINPlaybackSource *badVOD = [TWINPlaybackSource twitchVideoWithID:@"v12x45"
            channelLogin:nil title:nil error:&error];
        TWINAssert(badVOD == nil &&
                   [error.domain isEqualToString:TWINPlaybackSourceErrorDomain] &&
                   error.code == TWINPlaybackSourceErrorInvalidVideoID,
                   @"non-numeric VOD ID is rejected", &failures);

        error = nil;
        NSURL *allowedURL = [NSURL URLWithString:@"https://media.example.net/live/index.m3u8"];
        TWINPlaybackSource *hls = [TWINPlaybackSource authorizedHLSWithURL:allowedURL
            title:@"Authorized stream" error:&error];
        TWINAssert(hls != nil && hls.type == TWINPlaybackSourceTypeAuthorizedHLS &&
                   hls.nativeMediaSource && !hls.isTwitchSource &&
                   [hls.URL isEqual:allowedURL],
                   @"authorized HTTPS HLS source is accepted for AVPlayer", &failures);

        error = nil;
        TWINPlaybackSource *httpSource = [TWINPlaybackSource authorizedHLSWithURL:
            [NSURL URLWithString:@"http://media.example.net/live/index.m3u8"] title:nil error:&error];
        TWINAssert(httpSource == nil && error.code == TWINPlaybackSourceErrorInvalidHLSURL,
                   @"cleartext HTTP source is rejected", &failures);

        error = nil;
        TWINPlaybackSource *credentialSource = [TWINPlaybackSource authorizedHLSWithURL:
            [NSURL URLWithString:@"https://user:secret@media.example.net/live/index.m3u8"] title:nil error:&error];
        TWINAssert(credentialSource == nil && error.code == TWINPlaybackSourceErrorInvalidHLSURL,
                   @"credential-bearing HLS URL is rejected", &failures);

        error = nil;
        TWINPlaybackSource *twitchCDN = [TWINPlaybackSource authorizedHLSWithURL:
            [NSURL URLWithString:@"https://usher.ttvnw.net/api/channel/hls/test.m3u8"] title:nil error:&error];
        TWINAssert(twitchCDN == nil && error.code == TWINPlaybackSourceErrorTwitchMediaNotAllowed,
                   @"Twitch CDN source is rejected before AVPlayer", &failures);

        error = nil;
        TWINPlaybackSource *twitchRoot = [TWINPlaybackSource authorizedHLSWithURL:
            [NSURL URLWithString:@"https://twitch.tv/live/index.m3u8"] title:nil error:&error];
        TWINAssert(twitchRoot == nil && error.code == TWINPlaybackSourceErrorTwitchMediaNotAllowed,
                   @"the Twitch root domain is rejected", &failures);

        error = nil;
        TWINPlaybackSource *twitchSubdomain = [TWINPlaybackSource authorizedHLSWithURL:
            [NSURL URLWithString:@"https://video.twitch.tv/test.m3u8"] title:nil error:&error];
        TWINAssert(twitchSubdomain == nil && error.code == TWINPlaybackSourceErrorTwitchMediaNotAllowed,
                   @"Twitch subdomains are rejected by a domain-boundary check", &failures);

        error = nil;
        TWINPlaybackSource *twitchCDNRoot = [TWINPlaybackSource authorizedHLSWithURL:
            [NSURL URLWithString:@"https://edge.twitchcdn.net/video/index.m3u8"] title:nil error:&error];
        TWINAssert(twitchCDNRoot == nil && error.code == TWINPlaybackSourceErrorTwitchMediaNotAllowed,
                   @"Twitch CDN subdomains are rejected", &failures);

        error = nil;
        TWINPlaybackSource *lookalike = [TWINPlaybackSource authorizedHLSWithURL:
            [NSURL URLWithString:@"https://not-twitch.tv/live/index.m3u8"] title:nil error:&error];
        TWINAssert(lookalike != nil && lookalike.nativeMediaSource,
                   @"unrelated lookalike host is not falsely classified as Twitch", &failures);

        if (failures != 0) {
            NSLog(@"TWINPlaybackSource: %lu test(s) failed.", (unsigned long)failures);
            return 1;
        }
        NSLog(@"TWINPlaybackSource: all 14 behavioral checks passed.");
        return 0;
    }
}
