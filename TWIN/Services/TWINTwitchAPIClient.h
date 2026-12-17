#import <Foundation/Foundation.h>

typedef void (^TWINAPICompletion)(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error);

@interface TWINTwitchAPIClient : NSObject
+ (instancetype)sharedClient;
- (void)searchChannelsWithQuery:(NSString *)query completion:(TWINAPICompletion)completion;
- (void)searchCategoriesWithQuery:(NSString *)query completion:(TWINAPICompletion)completion;
@end
