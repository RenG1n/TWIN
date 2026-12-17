#import "TWINKeychainStore.h"
#import <Security/Security.h>

static NSString * const TWINKeychainService = @"com.rengin.twin.oauth";

@implementation TWINKeychainStore

+ (NSDictionary *)queryForKey:(NSString *)key {
    return @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: TWINKeychainService,
        (__bridge id)kSecAttrAccount: key
    };
}

+ (BOOL)saveString:(NSString *)value forKey:(NSString *)key error:(NSError **)error {
    if (value.length == 0 || key.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"TWIN.Keychain" code:1 userInfo:@{NSLocalizedDescriptionKey: @"A non-empty key and value are required."}];
        }
        return NO;
    }

    NSDictionary *query = [self queryForKey:key];
    NSDictionary *attributes = @{
        (__bridge id)kSecValueData: [value dataUsingEncoding:NSUTF8StringEncoding],
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    };

    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)attributes);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = [query mutableCopy];
        [item addEntriesFromDictionary:attributes];
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }

    if (status != errSecSuccess && error) {
        *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil];
    }
    return status == errSecSuccess;
}

+ (NSString *)stringForKey:(NSString *)key {
    if (key.length == 0) {
        return nil;
    }

    NSMutableDictionary *query = [[self queryForKey:key] mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;

    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || result == NULL) {
        return nil;
    }

    NSData *data = CFBridgingRelease(result);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

+ (BOOL)deleteValueForKey:(NSString *)key {
    if (key.length == 0) {
        return NO;
    }
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)[self queryForKey:key]);
    return status == errSecSuccess || status == errSecItemNotFound;
}

@end
