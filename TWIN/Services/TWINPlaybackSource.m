#import "TWINPlaybackSource.h"

NSString * const TWINPlaybackSourceErrorDomain = @"com.rengin.twin.playback-source";

static NSError *TWINPlaybackSourceMakeError(TWINPlaybackSourceErrorCode code, NSString *message) {
    return [NSError errorWithDomain:TWINPlaybackSourceErrorDomain code:code
        userInfo:@{NSLocalizedDescriptionKey: message ?: @"Некорректный источник воспроизведения."}];
}

static NSString *TWINPlaybackSourceTrim(NSString * _Nullable value) {
    return [(value ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString * _Nullable TWINPlaybackSourceNormalizeChannelLogin(NSString * _Nullable value) {
    NSString *login = TWINPlaybackSourceTrim(value).lowercaseString;
    if (login.length == 0 || login.length > 25) return nil;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789_"];
    return [login rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound ? login : nil;
}

static NSString * _Nullable TWINPlaybackSourceNormalizeVideoID(NSString * _Nullable value) {
    NSString *videoID = TWINPlaybackSourceTrim(value);
    if ([videoID hasPrefix:@"v"] || [videoID hasPrefix:@"V"]) videoID = [videoID substringFromIndex:1];
    if (videoID.length == 0) return nil;
    NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
    return [videoID rangeOfCharacterFromSet:[digits invertedSet]].location == NSNotFound ? videoID : nil;
}

static BOOL TWINPlaybackSourceIsTwitchMediaHost(NSString *host) {
    NSString *normalizedHost = [[host lowercaseString] stringByTrimmingCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"."]];
    NSArray<NSString *> *blockedDomains = @[@"twitch.tv", @"ttvnw.net", @"twitchcdn.net"];
    for (NSString *domain in blockedDomains) {
        if ([normalizedHost isEqualToString:domain] ||
            [normalizedHost hasSuffix:[@"." stringByAppendingString:domain]]) return YES;
    }
    return NO;
}

@interface TWINPlaybackSource ()
@property (nonatomic, assign, readwrite) TWINPlaybackSourceType type;
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite, nullable) NSString *channelLogin;
@property (nonatomic, copy, readwrite, nullable) NSString *videoID;
@property (nonatomic, copy, readwrite, nullable) NSURL *URL;
- (instancetype)initWithType:(TWINPlaybackSourceType)type title:(NSString *)title
                channelLogin:(nullable NSString *)channelLogin videoID:(nullable NSString *)videoID
                         URL:(nullable NSURL *)URL;
@end

@implementation TWINPlaybackSource

- (instancetype)initWithType:(TWINPlaybackSourceType)type title:(NSString *)title
                channelLogin:(nullable NSString *)channelLogin videoID:(nullable NSString *)videoID URL:(nullable NSURL *)URL {
    self = [super init];
    if (self) {
        _type = type;
        _title = [title copy] ?: @"Видео";
        _channelLogin = [channelLogin copy];
        _videoID = [videoID copy];
        _URL = [URL copy];
    }
    return self;
}

+ (nullable instancetype)twitchChannelWithLogin:(NSString *)login title:(nullable NSString *)title error:(NSError * _Nullable * _Nullable)error {
    NSString *normalizedLogin = TWINPlaybackSourceNormalizeChannelLogin(login);
    if (!normalizedLogin) {
        if (error) *error = TWINPlaybackSourceMakeError(TWINPlaybackSourceErrorInvalidChannelLogin,
            @"Логин Twitch должен содержать от 1 до 25 латинских букв, цифр или символов _.");
        return nil;
    }
    NSString *displayTitle = TWINPlaybackSourceTrim(title);
    if (displayTitle.length == 0) displayTitle = [@"@" stringByAppendingString:normalizedLogin];
    return [[self alloc] initWithType:TWINPlaybackSourceTypeTwitchChannel title:displayTitle
        channelLogin:normalizedLogin videoID:nil URL:nil];
}

+ (nullable instancetype)twitchVideoWithID:(NSString *)videoID channelLogin:(nullable NSString *)channelLogin
                             title:(nullable NSString *)title error:(NSError * _Nullable * _Nullable)error {
    NSString *normalizedVideoID = TWINPlaybackSourceNormalizeVideoID(videoID);
    if (!normalizedVideoID) {
        if (error) *error = TWINPlaybackSourceMakeError(TWINPlaybackSourceErrorInvalidVideoID,
            @"ID записи Twitch должен содержать только цифры.");
        return nil;
    }
    NSString *normalizedLogin = nil;
    if (TWINPlaybackSourceTrim(channelLogin).length > 0) {
        normalizedLogin = TWINPlaybackSourceNormalizeChannelLogin(channelLogin);
        if (!normalizedLogin) {
            if (error) *error = TWINPlaybackSourceMakeError(TWINPlaybackSourceErrorInvalidChannelLogin,
                @"Некорректный логин Twitch для записи канала.");
            return nil;
        }
    }
    NSString *displayTitle = TWINPlaybackSourceTrim(title);
    if (displayTitle.length == 0) displayTitle = @"Запись Twitch";
    return [[self alloc] initWithType:TWINPlaybackSourceTypeTwitchVOD title:displayTitle
        channelLogin:normalizedLogin videoID:normalizedVideoID URL:nil];
}

+ (nullable instancetype)authorizedHLSWithURL:(NSURL *)URL title:(nullable NSString *)title error:(NSError * _Nullable * _Nullable)error {
    NSString *scheme = URL.scheme.lowercaseString;
    BOOL validURL = URL != nil && [scheme isEqualToString:@"https"] &&
        URL.host.length > 0 && URL.user.length == 0 && URL.password.length == 0;
    if (!validURL) {
        if (error) *error = TWINPlaybackSourceMakeError(TWINPlaybackSourceErrorInvalidHLSURL,
            @"Для нативного движка нужен корректный HTTPS-адрес без логина и пароля в URL.");
        return nil;
    }
    if (TWINPlaybackSourceIsTwitchMediaHost(URL.host)) {
        if (error) *error = TWINPlaybackSourceMakeError(TWINPlaybackSourceErrorTwitchMediaNotAllowed,
            @"Видео Twitch должно воспроизводиться через официальный Embed-плеер, а не через AVPlayer.");
        return nil;
    }
    NSString *displayTitle = TWINPlaybackSourceTrim(title);
    if (displayTitle.length == 0) displayTitle = @"Разрешённый HLS";
    return [[self alloc] initWithType:TWINPlaybackSourceTypeAuthorizedHLS title:displayTitle
        channelLogin:nil videoID:nil URL:URL];
}

- (BOOL)isTwitchSource {
    return self.type == TWINPlaybackSourceTypeTwitchChannel || self.type == TWINPlaybackSourceTypeTwitchVOD;
}

- (BOOL)isNativeMediaSource {
    return self.type == TWINPlaybackSourceTypeAuthorizedHLS;
}

@end
