#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^TWINAPICompletion)(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error);

@interface TWINTwitchAPIClient : NSObject
+ (instancetype)sharedClient;
- (void)configureWithClientID:(NSString *)clientID accessToken:(NSString *)accessToken;
- (void)searchChannelsWithQuery:(NSString *)query completion:(TWINAPICompletion)completion;
- (void)searchCategoriesWithQuery:(NSString *)query completion:(TWINAPICompletion)completion;
- (void)getFollowedStreamsWithCompletion:(TWINAPICompletion)completion;
- (void)getTopStreamsWithCompletion:(TWINAPICompletion)completion;
- (void)getStreamsForGameID:(NSString *)gameID completion:(TWINAPICompletion)completion;
- (void)getVideosForChannelLogin:(NSString *)login completion:(TWINAPICompletion)completion;
- (void)getCurrentUserProfileWithCompletion:(TWINAPICompletion)completion;
@end

NS_ASSUME_NONNULL_END
