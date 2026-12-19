//
//  VKNotification.m
//

#import "VKNotification.h"
#import "VKUser.h"
#import "VKJson.h"
#import "VKFormat.h"

/**
 * Текст заголовка нового вида — без разметки.
 *
 * Заголовки приходят в вики-разметке (дамп vkk1.har):
 *
 *   '''[id731402640|Ярослав Амяго]''' подписался на ваши обновления
 *   Сегодня день рождения '''[id87070528|Дмитрия Бобкова]''' и …
 *
 * Тройной апостроф — это «жирным», а в скобках — ссылка. Скобки
 * разворачивал и раньше VKFormatPlainText, а апострофы оставались
 * в строке как есть — отсюда «'''3''' новых события» на экране.
 * Жирным в UILabel на iOS 5 не выделить (см. VKFormat.h), поэтому
 * разметка просто снимается.
 *
 * Только здесь, а не в VKFormatPlainText: там проходят и записи,
 * а в записи три апострофа подряд — это то, что человек написал.
 */
static NSString *VKNotificationPlain(NSString *text) {
    if (text.length == 0) return text;

    NSString *bare = [text stringByReplacingOccurrencesOfString:@"'''" withString:@""];
    return VKFormatPlainText(bare);
}

@implementation VKNotification

/**
 * Вид уведомления → строка и значок.
 *
 * Видов у ВКонтакте несколько десятков, и половина из них про то, чего
 * в этом клиенте нет вовсе. Разобрано то, что действительно приходит;
 * сверка идёт по началу имени, а не по полному совпадению, потому что
 * у каждого вида есть подвиды: like_post, like_comment_photo,
 * comment_video, mention_comment_photo и так далее.
 *
 * Неизвестный вид не выдаёт «Событие ВКонтакте» молча: он пишется в журнал,
 * чтобы его можно было добавить, а на экране вместо общей фразы показывается
 * текст самой записи — он всегда понятнее.
 */
+ (NSString *)describe:(NSString *)kind badge:(NSString **)badge {
    if (kind.length == 0) return nil;

    if ([kind hasPrefix:@"follow"]) {
        *badge = @"follow";
        return @"подписался на ваши обновления";
    }
    if ([kind hasPrefix:@"friend_accepted"]) {
        *badge = @"follow";
        return @"принял заявку в друзья";
    }
    if ([kind hasPrefix:@"friend_suggest"]) {
        *badge = @"follow";
        return @"предлагает добавиться в друзья";
    }

    // Отметки «нравится». Подвидов больше всего: запись, комментарий,
    // фотография, видео, обсуждение, товар.
    if ([kind hasPrefix:@"like"]) {
        *badge = @"like";

        if ([kind rangeOfString:@"comment"].location != NSNotFound) {
            return @"оценил ваш комментарий";
        }
        if ([kind rangeOfString:@"photo"].location != NSNotFound) {
            return @"оценил вашу фотографию";
        }
        if ([kind rangeOfString:@"video"].location != NSNotFound) {
            return @"оценил вашу видеозапись";
        }
        if ([kind rangeOfString:@"topic"].location != NSNotFound) {
            return @"оценил ваше сообщение в обсуждении";
        }
        return @"оценил вашу запись";
    }

    if ([kind hasPrefix:@"copy"] || [kind hasPrefix:@"repost"]) {
        *badge = @"repost";

        if ([kind rangeOfString:@"photo"].location != NSNotFound) {
            return @"поделился вашей фотографией";
        }
        if ([kind rangeOfString:@"video"].location != NSNotFound) {
            return @"поделился вашей видеозаписью";
        }
        return @"поделился вашей записью";
    }

    if ([kind hasPrefix:@"reply"]) {
        *badge = @"comment";
        return @"ответил вам";
    }

    if ([kind hasPrefix:@"comment"]) {
        *badge = @"comment";

        if ([kind rangeOfString:@"photo"].location != NSNotFound) {
            return @"прокомментировал вашу фотографию";
        }
        if ([kind rangeOfString:@"video"].location != NSNotFound) {
            return @"прокомментировал вашу видеозапись";
        }
        return @"прокомментировал вашу запись";
    }

    if ([kind hasPrefix:@"mention"]) {
        *badge = @"comment";

        if ([kind rangeOfString:@"comment"].location != NSNotFound) {
            return @"упомянул вас в комментарии";
        }
        return @"упомянул вас в записи";
    }

    if ([kind hasPrefix:@"wall_publish"]) {
        *badge = @"repost";
        return @"опубликовал новую запись";
    }
    if ([kind hasPrefix:@"wall"]) {
        *badge = @"repost";
        return @"написал на вашей стене";
    }

    if ([kind hasPrefix:@"birthday"]) {
        *badge = @"follow";
        return @"празднует день рождения";
    }
    if ([kind hasPrefix:@"gift"]) {
        *badge = @"like";
        return @"прислал подарок";
    }
    if ([kind hasPrefix:@"transfer"] || [kind hasPrefix:@"money"]) {
        *badge = @"like";
        return @"прислал перевод";
    }

    // Ни один вид не подошёл — запомним, чтобы дописать.
    NSLog(@"[VK2U/ответы] незнакомый вид уведомления: %@", kind);

    *badge = nil;
    return nil;
}

/**
 * Ищет в ответе номер того, кто это сделал.
 *
 * Устроено пёстро: у одних видов автор лежит прямо в `feedback` полем
 * `from_id`, у других `feedback` — это список («двадцать человек оценили»),
 * у третьих автор виден только в `parent`. Имена полей тоже разные:
 * from_id, owner_id, user_id, а в списках — просто id.
 *
 * Поэтому не перечисляем случаи, а обходим ответ вглубь и берём первый
 * похожий на номер страницы. Глубина ограничена: ответ бывает с деревом
 * пересланных записей, и спускаться в него незачем.
 */
+ (long long)findAuthorIn:(id)node depth:(int)depth {
    if (depth > 3 || node == nil) return 0;

    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dictionary = (NSDictionary *)node;
        NSArray *keys = [NSArray arrayWithObjects:@"from_id", @"owner_id", @"user_id",
                                                  @"source_id", @"reply_owner_id", nil];
        NSUInteger i;

        for (i = 0; i < keys.count; i++) {
            long long value = VKJsonLongLong(dictionary, [keys objectAtIndex:i]);
            if (value != 0) return value;
        }

        // Вложенные списки — «items» у отзывов со многими авторами.
        NSArray *items = VKJsonArray(dictionary, @"items");
        if (items.count > 0) {
            long long value = [self findAuthorIn:items depth:depth + 1];
            if (value != 0) return value;
        }

        // В списках людей номер лежит просто в id — но только там: у записи
        // id это её собственный номер, и принять его за автора нельзя.
        if (items == nil && VKJsonString(dictionary, @"first_name") != nil) {
            return VKJsonLongLong(dictionary, @"id");
        }

        return 0;
    }

    if ([node isKindOfClass:[NSArray class]]) {
        NSArray *array = (NSArray *)node;
        NSUInteger i;

        for (i = 0; i < array.count && i < 4; i++) {
            long long value = [self findAuthorIn:[array objectAtIndex:i] depth:depth + 1];
            if (value != 0) return value;
        }
    }

    return 0;
}

/// Текст самой записи или комментария — вторая строка ячейки. Лежит он
/// каждый раз в другом месте, потому и проверок несколько.
+ (NSString *)findTextIn:(id)node depth:(int)depth {
    if (depth > 3 || node == nil) return nil;

    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dictionary = (NSDictionary *)node;

        NSString *text = VKJsonString(dictionary, @"text");
        if (text.length > 0) return text;

        NSArray *items = VKJsonArray(dictionary, @"items");
        if (items.count > 0) return [self findTextIn:items depth:depth + 1];

        return nil;
    }

    if ([node isKindOfClass:[NSArray class]]) {
        NSArray *array = (NSArray *)node;
        NSUInteger i;

        for (i = 0; i < array.count && i < 4; i++) {
            NSString *text = [self findTextIn:[array objectAtIndex:i] depth:depth + 1];
            if (text.length > 0) return text;
        }
    }

    return nil;
}

/**
 * Короткий пересказ уведомления для журнала.
 *
 * Экран «Ответы» пустует в двух случаях, и снаружи они неотличимы:
 * сервер не прислал ничего — или прислал в виде, которого разбор не знает.
 * Поэтому первое уведомление каждой страницы уходит в журнал как есть,
 * обрезанное до трёхсот знаков: по нему сразу видно, что чинить.
 */
+ (void)traceFirst:(NSDictionary *)item {
    NSData *json = [NSJSONSerialization dataWithJSONObject:item options:0 error:NULL];
    if (json == nil) return;

    NSString *text = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    if (text.length > 300) text = [text substringToIndex:300];

    NSLog(@"[VK2U/ответы] первое уведомление: %@", text);
}

/**
 * Первая попавшаяся картинка в уведомлении.
 *
 * У старого вида картинка — это аватарка автора, и она берётся из списка
 * `profiles`. У нового автора нет вовсе: вместо него у события своя
 * картинка, и лежит она то в `image`, то в `icon_url`, то внутри
 * `main_item`. Перечислять эти места по одному — гиблое дело, поэтому
 * ответ обходится вглубь до первого адреса.
 *
 * Из набора размеров берётся тот, что ближе к ста точкам: аватарка
 * в списке ровно такая, а тянуть картинку в тысячу точек ради неё —
 * это лишние полмегабайта на строку.
 */
+ (NSString *)findImageIn:(id)node depth:(int)depth {
    if (depth > 4 || node == nil) return nil;

    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dictionary = (NSDictionary *)node;

        NSArray *direct = [NSArray arrayWithObjects:@"photo_100", @"photo_200", @"photo_50",
                                                    @"icon_url", @"url", @"src", nil];

        for (NSUInteger i = 0; i < direct.count; i++) {
            NSString *value = VKJsonString(dictionary, [direct objectAtIndex:i]);
            if ([value hasPrefix:@"http"]) return value;
        }

        NSArray *nested = [NSArray arrayWithObjects:@"image", @"images", @"icon",
                                                    @"main_item", @"photo", @"header", nil];

        for (NSUInteger i = 0; i < nested.count; i++) {
            NSString *found = [self findImageIn:[dictionary objectForKey:[nested objectAtIndex:i]]
                                          depth:depth + 1];
            if (found.length > 0) return found;
        }

        return nil;
    }

    if ([node isKindOfClass:[NSArray class]]) {
        NSArray *array = (NSArray *)node;

        // Набор размеров: ищем ближайший к сотне точек сверху.
        NSString *best = nil;
        NSInteger bestWidth = 0;

        for (NSUInteger i = 0; i < array.count; i++) {
            id item = [array objectAtIndex:i];
            if (![item isKindOfClass:[NSDictionary class]]) continue;

            NSString *address = VKJsonString(item, @"url");
            if (![address hasPrefix:@"http"]) continue;

            NSInteger width = VKJsonInteger(item, @"width");

            if (best == nil || (width >= 100 && (bestWidth < 100 || width < bestWidth))) {
                best = address;
                bestWidth = width;
            }
        }

        if (best.length > 0) return best;

        for (NSUInteger i = 0; i < array.count && i < 4; i++) {
            NSString *found = [self findImageIn:[array objectAtIndex:i] depth:depth + 1];
            if (found.length > 0) return found;
        }
    }

    return nil;
}

+ (NSArray *)notificationsFromResponse:(NSDictionary *)response {
    NSMutableArray *result = [NSMutableArray array];
    if (![response isKindOfClass:[NSDictionary class]]) return result;

    NSMutableDictionary *peers = [VKUser peersFromProfiles:VKJsonArray(response, @"profiles")
                                                    groups:VKJsonArray(response, @"groups")];

    NSArray *items = VKJsonArray(response, @"items");

    // Новый вид ответа: уведомления сложены в `notifications` внутри
    // каждой записи списка, а сам список — это дни. Такое ВКонтакте
    // отдаёт новым клиентам, а мы представляемся именно новым.
    if (items.count > 0 && VKJsonArray(VKJsonDictionaryAt(items, 0), @"notifications") != nil) {
        NSMutableArray *flat = [NSMutableArray array];

        for (NSUInteger i = 0; i < items.count; i++) {
            NSArray *inner = VKJsonArray(VKJsonDictionaryAt(items, i), @"notifications");
            if (inner.count > 0) [flat addObjectsFromArray:inner];
        }

        items = flat;
    }

    if (items.count > 0) [self traceFirst:VKJsonDictionaryAt(items, 0)];

    NSLog(@"[VK2U/ответы] пришло %lu уведомлений", (unsigned long)items.count);

    for (NSUInteger i = 0; i < items.count; i++) {
        NSDictionary *item = VKJsonDictionaryAt(items, i);
        if (item == nil) continue;

        VKNotification *notification = [[VKNotification alloc] init];
        notification.date = VKJsonDouble(item, @"date");

        id feedback = [item objectForKey:@"feedback"];
        id parent = [item objectForKey:@"parent"];

        NSString *badge = nil;
        NSString *action = [self describe:VKJsonString(item, @"type") badge:&badge];
        notification.badge = badge;

        long long authorId = [self findAuthorIn:feedback depth:0];
        if (authorId == 0) authorId = [self findAuthorIn:parent depth:0];

        notification.author = [peers objectForKey:[NSNumber numberWithLongLong:authorId]];

        // Аватарка автора, а если автора нет — картинка самого события.
        notification.photoURL = notification.author.photo;
        if (notification.photoURL.length == 0) {
            notification.photoURL = [self findImageIn:item depth:0];
        }

        NSString *detail = [self findTextIn:feedback depth:0];
        if (detail.length == 0) detail = [self findTextIn:parent depth:0];

        // У нового вида готовая фраза лежит прямо в уведомлении: и сам
        // заголовок («Илья оценил вашу запись»), и отрывок записи.
        NSString *ready = VKJsonString(VKJsonDictionary(item, @"header"), @"text");
        if (ready.length == 0) ready = VKJsonString(item, @"header");

        NSString *excerpt = VKJsonString(VKJsonDictionary(item, @"main_item"), @"text");
        if (excerpt.length > 0 && detail.length == 0) detail = excerpt;

        // У ответа на комментарий заголовок кончается двоеточием
        // («Илья ответил:»), а сам ответ лежит полем `text` рядом.
        if (detail.length == 0) detail = VKJsonString(item, @"text");

        /*
         * Куда вести по нажатию — сервер пишет сам, в `action.url`.
         *
         * Сгруппированное («3 новых события в сообществе …») адреса
         * не несёт: там `action.type = ungroup`, и раскрывать его надо
         * отдельным запросом. Но номер сообщества в нём бывает — туда
         * и ведём: события-то его.
         */
        NSDictionary *press = VKJsonDictionary(item, @"action");
        notification.address = VKJsonString(press, @"url");

        if (notification.address.length == 0) {
            long long group = VKJsonLongLong(VKJsonDictionary(press, @"context"), @"group_id");
            if (group > 0) {
                notification.address = [NSString stringWithFormat:@"https://vk.ru/club%lld", group];
            }
        }

        // Разметка ВКонтакте — [id123|Имя] — в тексте уведомления попадается
        // так же часто, как в записях, и выглядит в ячейке как мусор.
        detail = VKNotificationPlain(detail);

        if (action == nil && ready.length > 0) {
            // Готовую фразу сервер уже сложил с именем, поэтому имя автора
            // ячейка в этом случае не приписывает — см. VKNotificationsViewController.
            notification.text = VKNotificationPlain(ready);
            notification.detail = detail;
            notification.badge = @"comment";

            [result addObject:notification];
            continue;
        }

        if (action != nil) {
            notification.text = action;
            notification.detail = detail;
        } else {
            // Вид не разобран: вместо общей фразы показываем то, что есть.
            // Ячейка от этого остаётся осмысленной, а не превращается
            // в четырнадцать одинаковых строк.
            notification.text = detail.length > 0 ? @"упоминает вас" : @"новое событие";
            notification.detail = detail;
        }

        [result addObject:notification];
    }

    return result;
}

@end
