//
//  VKJson.h
//  VK2U — осторожное чтение разобранного JSON.
//
//  NSJSONSerialization отдаёт NSNull там, где в ответе было null, и это
//  не то же самое, что отсутствующий ключ: `[nsnull length]` — падение,
//  а не ноль. У ВКонтакте null приходит в самых обычных местах: город,
//  которого не указали, фотография, которой нет, последнее сообщение
//  в пустой беседе.
//
//  Поэтому весь разбор ответов идёт через эти функции. Каждая проверяет
//  и тип: если под ключом оказалось не то, чего ждали, возвращается пусто,
//  а не приводится силой.
//

#import <Foundation/Foundation.h>

NSString *VKJsonString(NSDictionary *source, NSString *key);
long long VKJsonLongLong(NSDictionary *source, NSString *key);
NSInteger VKJsonInteger(NSDictionary *source, NSString *key);
double VKJsonDouble(NSDictionary *source, NSString *key);
BOOL VKJsonBool(NSDictionary *source, NSString *key);
NSArray *VKJsonArray(NSDictionary *source, NSString *key);
NSDictionary *VKJsonDictionary(NSDictionary *source, NSString *key);

/// Элемент массива с проверкой типа и границ — массивы в ответах тоже
/// бывают неоднородными.
NSDictionary *VKJsonDictionaryAt(NSArray *source, NSUInteger index);
