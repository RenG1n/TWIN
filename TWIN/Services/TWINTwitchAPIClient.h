#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^TWINAPICompletion)(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error);
typedef void (^TWINAPIPaginatedCompletion)(NSArray<NSDictionary *> * _Nullable items, NSString * _Nullable nextCursor, NSError * _Nullable error);

@interface TWINTwitchAPIClient : NSObject
+ (instancetype)sharedClient;
- (void)configureWithClientID:(NSString *)clientID accessToken:(NSString *)accessToken;
- (void)searchChannelsWithQuery:(NSString *)query completion:(TWINAPICompletion)completion;
- (void)searchCategoriesWithQuery:(NSString *)query completion:(TWINAPICompletion)completion;
- (void)getFollowedStreamsWithCompletion:(TWINAPICompletion)completion;
- (void)getFollowedChannelsAfterCursor:(nullable NSString *)cursor completion:(TWINAPIPaginatedCompletion)completion;
- (void)getTopStreamsWithCompletion:(TWINAPICompletion)completion;
- (void)getUsersForIDs:(NSArray<NSString *> *)userIDs completion:(TWINAPICompletion)completion;
- (void)getStreamsForGameID:(NSString *)gameID completion:(TWINAPICompletion)completion;
- (void)getVideosForChannelLogin:(NSString *)login completion:(TWINAPICompletion)completion;
- (void)getCurrentUserProfileWithCompletion:(TWINAPICompletion)completion;
@end

NS_ASSUME_NONNULL_END
