#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TWINPlaybackSourceType) {
    TWINPlaybackSourceTypeTwitchChannel = 0,
    TWINPlaybackSourceTypeTwitchVOD,
    TWINPlaybackSourceTypeAuthorizedHLS
};

typedef NS_ENUM(NSInteger, TWINPlaybackSourceErrorCode) {
    TWINPlaybackSourceErrorInvalidChannelLogin = 1,
    TWINPlaybackSourceErrorInvalidVideoID = 2,
    TWINPlaybackSourceErrorInvalidHLSURL = 3,
    TWINPlaybackSourceErrorTwitchMediaNotAllowed = 4
};

FOUNDATION_EXPORT NSString * const TWINPlaybackSourceErrorDomain;

// Immutable, validated description of requested media. Twitch sources stay
// on the official Embed backend; only authorized non-Twitch HLS reaches AVPlayer.
@interface TWINPlaybackSource : NSObject

@property (nonatomic, assign, readonly) TWINPlaybackSourceType type;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly, nullable) NSString *channelLogin;
@property (nonatomic, copy, readonly, nullable) NSString *videoID;
@property (nonatomic, copy, readonly, nullable) NSURL *URL;
@property (nonatomic, assign, readonly, getter=isTwitchSource) BOOL twitchSource;
@property (nonatomic, assign, readonly, getter=isNativeMediaSource) BOOL nativeMediaSource;

+ (nullable instancetype)twitchChannelWithLogin:(NSString *)login title:(nullable NSString *)title error:(NSError * _Nullable * _Nullable)error;
+ (nullable instancetype)twitchVideoWithID:(NSString *)videoID channelLogin:(nullable NSString *)channelLogin title:(nullable NSString *)title error:(NSError * _Nullable * _Nullable)error;
+ (nullable instancetype)authorizedHLSWithURL:(NSURL *)URL title:(nullable NSString *)title error:(NSError * _Nullable * _Nullable)error;

- (instancetype)init NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
