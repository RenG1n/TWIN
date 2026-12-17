#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^TWINOAuthCompletion)(BOOL success, NSError * _Nullable error);
typedef void (^TWINOAuthDeviceCodeHandler)(NSString *verificationURL, NSString *userCode, NSTimeInterval expiresIn);

@interface TWINOAuthManager : NSObject
+ (instancetype)sharedManager;
- (void)authorizeFromViewController:(UIViewController *)viewController completion:(TWINOAuthCompletion)completion;
- (void)authorizeWithDeviceCode:(TWINOAuthDeviceCodeHandler)deviceCodeHandler completion:(TWINOAuthCompletion)completion;
- (void)cancelDeviceAuthorization;
- (nullable NSString *)storedAccessToken;
- (void)validateStoredSessionIfNeeded;
- (void)signOut;
@end

NS_ASSUME_NONNULL_END
