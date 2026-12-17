#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^TWINOAuthCompletion)(BOOL success, NSError * _Nullable error);

@interface TWINOAuthManager : NSObject
+ (instancetype)sharedManager;
- (void)authorizeFromViewController:(UIViewController *)viewController completion:(TWINOAuthCompletion)completion;
- (nullable NSString *)storedAccessToken;
- (void)validateStoredSessionIfNeeded;
- (void)signOut;
@end

NS_ASSUME_NONNULL_END
