#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class TWINChatManager;

@protocol TWINChatManagerDelegate <NSObject>
- (void)chatManager:(TWINChatManager *)manager didReceiveMessageFromUser:(NSString *)username displayName:(NSString *)displayName color:(nullable NSString *)color badges:(NSArray<NSString *> *)badges text:(NSString *)text;
- (void)chatManager:(TWINChatManager *)manager didUpdateStatus:(NSString *)status;
@end

@interface TWINChatManager : NSObject
@property (nonatomic, weak, nullable) id<TWINChatManagerDelegate> delegate;
- (void)startWithChannel:(NSString *)channel username:(NSString *)username accessToken:(NSString *)accessToken;
- (void)sendMessage:(NSString *)message completion:(void (^)(NSError * _Nullable error))completion;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
