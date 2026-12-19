//
//  VKJson.m
//

#import "VKJson.h"

static id VKJsonValue(NSDictionary *source, NSString *key) {
    if (![source isKindOfClass:[NSDictionary class]] || key == nil) return nil;

    id value = [source objectForKey:key];
    if (value == nil || value == [NSNull null]) return nil;

    return value;
}

NSString *VKJsonString(NSDictionary *source, NSString *key) {
    id value = VKJsonValue(source, key);

    if ([value isKindOfClass:[NSString class]]) return value;

    // Числа под видом строк — обычное дело: например, идентификатор беседы
    // приходит то числом, то строкой, смотря какой метод отвечает.
    if ([value isKindOfClass:[NSNumber class]]) return [value stringValue];

    return nil;
}

long long VKJsonLongLong(NSDictionary *source, NSString *key) {
    id value = VKJsonValue(source, key);
    if ([value respondsToSelector:@selector(longLongValue)]) return [value longLongValue];
    return 0;
}

NSInteger VKJsonInteger(NSDictionary *source, NSString *key) {
    id value = VKJsonValue(source, key);
    if ([value respondsToSelector:@selector(integerValue)]) return [value integerValue];
    return 0;
}

double VKJsonDouble(NSDictionary *source, NSString *key) {
    id value = VKJsonValue(source, key);
    if ([value respondsToSelector:@selector(doubleValue)]) return [value doubleValue];
    return 0.0;
}

BOOL VKJsonBool(NSDictionary *source, NSString *key) {
    id value = VKJsonValue(source, key);
    if ([value respondsToSelector:@selector(boolValue)]) return [value boolValue];
    return NO;
}

NSArray *VKJsonArray(NSDictionary *source, NSString *key) {
    id value = VKJsonValue(source, key);
    return [value isKindOfClass:[NSArray class]] ? value : nil;
}

NSDictionary *VKJsonDictionary(NSDictionary *source, NSString *key) {
    id value = VKJsonValue(source, key);
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

NSDictionary *VKJsonDictionaryAt(NSArray *source, NSUInteger index) {
    if (![source isKindOfClass:[NSArray class]] || index >= source.count) return nil;

    id value = [source objectAtIndex:index];
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}
