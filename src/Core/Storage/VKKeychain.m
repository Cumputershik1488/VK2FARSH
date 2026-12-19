//
//  VKKeychain.m
//

#import "VKKeychain.h"

#import <Security/Security.h>

static NSString *const VKKeychainService = @"ru.computershik.vk2u";
static NSString *const VKFallbackPrefix = @"secure.";

static BOOL gUsingFallback = NO;

@implementation VKKeychain

/**
 * Запрос к связке.
 *
 * Словарь собирается методами, а не литералом: под @{…} лежит метод из
 * iOS 6, а нижняя граница здесь 5.0.
 *
 * kSecAttrAccessibleAfterFirstUnlock, а не …WhenUnlocked: LongPoll работает
 * и при запертом экране, и запись, недоступную до разблокировки, он бы
 * не прочитал.
 */
+ (NSMutableDictionary *)queryForKey:(NSString *)key {
    NSMutableDictionary *query = [NSMutableDictionary dictionary];

    [query setObject:(__bridge id)kSecClassGenericPassword forKey:(__bridge id)kSecClass];
    [query setObject:VKKeychainService forKey:(__bridge id)kSecAttrService];
    [query setObject:key forKey:(__bridge id)kSecAttrAccount];

    return query;
}

+ (NSString *)stringForKey:(NSString *)key {
    NSMutableDictionary *query = [self queryForKey:key];
    [query setObject:(__bridge id)kCFBooleanTrue forKey:(__bridge id)kSecReturnData];
    [query setObject:(__bridge id)kSecMatchLimitOne forKey:(__bridge id)kSecMatchLimit];

    CFTypeRef found = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &found);

    if (status == errSecSuccess && found != NULL) {
        NSData *data = (__bridge_transfer NSData *)found;
        NSString *value = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (value.length > 0) return value;
    }

    // Запасной ящик: если когда-то сохраняли туда, оттуда и читаем.
    NSString *fallbackKey = [VKFallbackPrefix stringByAppendingString:key];
    return [[NSUserDefaults standardUserDefaults] stringForKey:fallbackKey];
}

+ (BOOL)setString:(NSString *)value forKey:(NSString *)key {
    [self removeKey:key];

    if (value.length == 0) return YES;

    NSMutableDictionary *item = [self queryForKey:key];
    [item setObject:[value dataUsingEncoding:NSUTF8StringEncoding]
             forKey:(__bridge id)kSecValueData];
    [item setObject:(__bridge id)kSecAttrAccessibleAfterFirstUnlock
             forKey:(__bridge id)kSecAttrAccessible];

    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);

    if (status == errSecSuccess) {
        gUsingFallback = NO;
        return YES;
    }

    // -34018 (errSecMissingEntitlement) — самый частый отказ: подпись без
    // группы доступа. Приложение продолжает работать, но токен ложится
    // в настройки, и это надо видеть.
    NSLog(@"[VK2U/связка] не сохранилось «%@» (код %ld) — кладу в настройки",
          key, (long)status);

    gUsingFallback = YES;

    NSString *fallbackKey = [VKFallbackPrefix stringByAppendingString:key];
    [[NSUserDefaults standardUserDefaults] setObject:value forKey:fallbackKey];
    [[NSUserDefaults standardUserDefaults] synchronize];

    return NO;
}

+ (void)removeKey:(NSString *)key {
    SecItemDelete((__bridge CFDictionaryRef)[self queryForKey:key]);

    NSString *fallbackKey = [VKFallbackPrefix stringByAppendingString:key];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:fallbackKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (BOOL)usingFallbackStorage {
    return gUsingFallback;
}

@end
