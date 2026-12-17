#import <Foundation/Foundation.h>

@interface TWINKeychainStore : NSObject
+ (BOOL)saveString:(NSString *)value forKey:(NSString *)key error:(NSError * _Nullable * _Nullable)error;
+ (nullable NSString *)stringForKey:(NSString *)key;
+ (BOOL)deleteValueForKey:(NSString *)key;
@end
