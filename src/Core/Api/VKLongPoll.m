//
//  VKLongPoll.m
//

#import "VKLongPoll.h"
#import "VKApi.h"
#import "VKHttp.h"
#import "VKJson.h"
#import "VKSession.h"

NSString *const VKLongPollMessageNotification = @"VKLongPollMessage";
NSString *const VKLongPollCountersNotification = @"VKLongPollCounters";
NSString *const VKLongPollTypingNotification = @"VKLongPollTyping";
NSString *const VKLongPollMessageEditedNotification = @"VKLongPollMessageEdited";
NSString *const VKLongPollMessageDeletedNotification = @"VKLongPollMessageDeleted";
NSString *const VKLongPollReadNotification = @"VKLongPollRead";
NSString *const VKLongPollChatClearedNotification = @"VKLongPollChatCleared";
NSString *const VKLongPollOnlineNotification = @"VKLongPollOnline";
NSString *const VKLongPollCallNotification = @"VKLongPollCall";

/// Сколько сервер держит запрос, прежде чем ответить пустым списком.
/// Двадцать пять секунд — то же, что у настоящего приложения.
static const NSInteger VKLongPollWait = 25;

/// Пауза после отказа, чтобы не долбить сервер в цикле при обрыве связи.
static const NSTimeInterval VKLongPollRetryDelay = 5.0;

@implementation VKLongPoll {
    dispatch_queue_t _queue;
    BOOL _running;
    NSLock *_lock;

    NSString *_server;
    NSString *_key;
    long long _ts;
}

+ (VKLongPoll *)shared {
    static VKLongPoll *poll = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ poll = [[VKLongPoll alloc] init]; });
    return poll;
}

- (id)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("ru.computershik.vk2u.longpoll", DISPATCH_QUEUE_SERIAL);
        _lock = [[NSLock alloc] init];
    }
    return self;
}

- (BOOL)isRunning {
    [_lock lock];
    BOOL running = _running;
    [_lock unlock];
    return running;
}

- (void)start {
    [_lock lock];
    if (_running) {
        [_lock unlock];
        return;
    }
    _running = YES;
    [_lock unlock];

    NSLog(@"[VK2U/LongPoll] запуск");

    dispatch_async(_queue, ^{ [self loop]; });
}

- (void)stop {
    [_lock lock];
    _running = NO;
    _server = nil;
    [_lock unlock];
}

#pragma mark - Цикл

/// Адрес сервера приходит без схемы: «api.vk.ru/ruim310674350».
- (BOOL)obtainServer {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:@"3" forKey:@"lp_version"];
    [params setObject:@"1" forKey:@"need_pts"];

    NSError *error = nil;
    id answer = [[VKApi shared] callSync:@"messages.getLongPollServer"
                                  params:params
                                   error:&error];

    if (![answer isKindOfClass:[NSDictionary class]]) {
        NSLog(@"[VK2U/LongPoll] не выдан сервер: %@", [VKApi describeError:error]);
        return NO;
    }

    _server = VKJsonString(answer, @"server");
    _key = VKJsonString(answer, @"key");
    _ts = VKJsonLongLong(answer, @"ts");

    if (_server.length == 0 || _key.length == 0) return NO;

    if (![_server hasPrefix:@"http"]) {
        _server = [@"https://" stringByAppendingString:_server];
    }

    NSLog(@"[VK2U/LongPoll] сервер %@, отметка %lld", _server, _ts);
    return YES;
}

- (void)loop {
    while ([self isRunning]) {
        if ([VKSession current].accessToken.length == 0) {
            [self stop];
            return;
        }

        if (_server == nil && ![self obtainServer]) {
            [NSThread sleepForTimeInterval:VKLongPollRetryDelay];
            continue;
        }

        NSString *url = [NSString stringWithFormat:
                         @"%@?act=a_check&key=%@&ts=%lld&wait=%ld&mode=106&version=3",
                         _server, [VKHttp escape:_key], _ts, (long)VKLongPollWait];

        NSMutableURLRequest *request = [NSMutableURLRequest
                                        requestWithURL:[NSURL URLWithString:url]];
        // Ждать дольше, чем ждёт сервер: иначе мы обрываем его собственный
        // ответ ровно в тот миг, когда он собирался его отдать.
        request.timeoutInterval = VKLongPollWait + 10;

        NSHTTPURLResponse *response = nil;
        NSError *error = nil;
        NSData *data = [VKHttp sendSynchronousRequest:request response:&response error:&error];

        if (![self isRunning]) return;

        if (data == nil) {
            NSLog(@"[VK2U/LongPoll] обрыв: %@", error.localizedDescription);
            [NSThread sleepForTimeInterval:VKLongPollRetryDelay];
            continue;
        }

        id parsed = [VKApi parseJson:data error:NULL];
        if (![parsed isKindOfClass:[NSDictionary class]]) {
            [NSThread sleepForTimeInterval:VKLongPollRetryDelay];
            continue;
        }

        NSDictionary *answer = (NSDictionary *)parsed;
        NSInteger failed = VKJsonInteger(answer, @"failed");

        if (failed != 0) {
            // 1 — отметка устарела, сервер прислал новую;
            // 2 и 3 — ключ протух или история потеряна: берём сервер заново.
            if (failed == 1) {
                _ts = VKJsonLongLong(answer, @"ts");
            } else {
                NSLog(@"[VK2U/LongPoll] сервер просит обновиться (%ld)", (long)failed);
                _server = nil;
            }
            continue;
        }

        _ts = VKJsonLongLong(answer, @"ts");

        [self handleUpdates:VKJsonArray(answer, @"updates")];
    }
}

#pragma mark - Разбор событий

/**
 * Событие приходит массивом, где первый элемент — его вид.
 *
 * Разобрано всё, что меняет видимое на экране:
 *
 *   2  — поставлен флаг: 128 или 131072 означают «удалено»
 *   3  — снят флаг: те же биты означают возврат, бит 1 — прочтение
 *   4  — новое сообщение: [4, id, флаги, peer_id, время, текст, {…}, {влож.}]
 *   5  — сообщение отредактировано (те же поля, что у нового)
 *   6  — прочитаны входящие до id
 *   7  — прочитаны исходящие до id
 *   8  — человек вошёл: [8, -id, приложение]
 *   9  — человек вышел
 *   13 — переписка очищена целиком
 *   18 — к сообщению дорисовали сниппет — для нас это та же правка
 *   61 — набирает текст в личной переписке
 *   62 — набирает текст в беседе
 *   63 — набирают текст несколько человек
 *   64 — записывает голосовое
 *   80 — сменился счётчик непрочитанных
 *   115 — звонок
 *
 * Остальные виды (правка настроек уведомлений, смена данных беседы,
 * служебные сбросы кеша) на то, что нарисовано, не влияют: их имена
 * пишутся в журнал отладочной сборки — если понадобятся, будет видно.
 */
- (void)handleUpdates:(NSArray *)updates {
    for (NSUInteger i = 0; i < updates.count; i++) {
        id item = [updates objectAtIndex:i];
        if (![item isKindOfClass:[NSArray class]]) continue;

        NSArray *update = (NSArray *)item;
        if (update.count == 0) continue;

        NSInteger kind = [[update objectAtIndex:0] integerValue];

        if (kind == 4 && update.count >= 6) {
            long long messageId = [[update objectAtIndex:1] longLongValue];
            NSInteger flags = [[update objectAtIndex:2] integerValue];
            long long peerId = [[update objectAtIndex:3] longLongValue];
            NSTimeInterval date = [[update objectAtIndex:4] doubleValue];
            NSString *text = [[update objectAtIndex:5] description];

            // Второй бит флагов — «исходящее». Своё сообщение тоже приходит
            // сюда: его отправили с другого устройства.
            BOOL outgoing = (flags & 2) != 0;

            // В личной переписке автор — сам собеседник; в беседе он лежит
            // в дополнительных полях под ключом from.
            long long fromId = outgoing ? [VKSession current].userId : peerId;

            if (update.count >= 7) {
                id extra = [update objectAtIndex:6];
                if ([extra isKindOfClass:[NSDictionary class]]) {
                    NSString *from = VKJsonString((NSDictionary *)extra, @"from");
                    if (from.length > 0) fromId = [from longLongValue];
                }
            }

            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            [info setObject:[NSNumber numberWithLongLong:messageId] forKey:@"messageId"];
            [info setObject:[NSNumber numberWithLongLong:peerId] forKey:@"peerId"];
            [info setObject:[NSNumber numberWithLongLong:fromId] forKey:@"fromId"];
            [info setObject:[NSNumber numberWithDouble:date] forKey:@"date"];
            [info setObject:(text != nil ? text : @"") forKey:@"text"];
            [info setObject:[NSNumber numberWithBool:outgoing] forKey:@"outgoing"];

            [self post:VKLongPollMessageNotification info:info];

        } else if ((kind == 5 || kind == 18) && update.count >= 6) {
            // Правка приходит теми же полями, что и новое сообщение.
            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            [info setObject:[NSNumber numberWithLongLong:
                             [[update objectAtIndex:1] longLongValue]] forKey:@"messageId"];
            [info setObject:[NSNumber numberWithLongLong:
                             [[update objectAtIndex:3] longLongValue]] forKey:@"peerId"];
            [info setObject:[[update objectAtIndex:5] description] forKey:@"text"];

            [self post:VKLongPollMessageEditedNotification info:info];

        } else if ((kind == 2 || kind == 3) && update.count >= 4) {
            /*
             * Флаги сообщения. Нас занимают два бита:
             *
             *   128 (DELETED) и 131072 (DELETED_FOR_ALL) — сообщение
             *   убрано; событие 2 ставит эти биты, событие 3 снимает,
             *   то есть возвращает сообщение обратно.
             *
             * Первый бит (UNREAD) снимается при прочтении, но о прочтении
             * сервер шлёт и отдельные события 6 и 7 — их и слушаем.
             */
            NSInteger flags = [[update objectAtIndex:2] integerValue];
            if ((flags & 128) == 0 && (flags & 131072) == 0) continue;

            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            [info setObject:[NSNumber numberWithLongLong:
                             [[update objectAtIndex:1] longLongValue]] forKey:@"messageId"];
            [info setObject:[NSNumber numberWithLongLong:
                             [[update objectAtIndex:3] longLongValue]] forKey:@"peerId"];
            [info setObject:[NSNumber numberWithBool:(kind == 3)] forKey:@"restored"];

            [self post:VKLongPollMessageDeletedNotification info:info];

        } else if ((kind == 6 || kind == 7) && update.count >= 3) {
            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            [info setObject:[NSNumber numberWithLongLong:
                             [[update objectAtIndex:1] longLongValue]] forKey:@"peerId"];
            [info setObject:[NSNumber numberWithLongLong:
                             [[update objectAtIndex:2] longLongValue]] forKey:@"messageId"];
            [info setObject:[NSNumber numberWithBool:(kind == 7)] forKey:@"outgoing"];

            [self post:VKLongPollReadNotification info:info];

        } else if ((kind == 8 || kind == 9) && update.count >= 2) {
            // Номер приходит со знаком минус — так сервер отличает эти
            // события от прочих.
            long long userId = -[[update objectAtIndex:1] longLongValue];

            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            [info setObject:[NSNumber numberWithLongLong:userId] forKey:@"userId"];
            [info setObject:[NSNumber numberWithBool:(kind == 8)] forKey:@"online"];

            if (update.count >= 3) {
                [info setObject:[NSNumber numberWithInteger:
                                 [[update objectAtIndex:2] integerValue]] forKey:@"application"];
            }

            [self post:VKLongPollOnlineNotification info:info];

        } else if (kind == 13 && update.count >= 2) {
            NSDictionary *info = [NSDictionary dictionaryWithObject:
                                  [NSNumber numberWithLongLong:
                                   [[update objectAtIndex:1] longLongValue]] forKey:@"peerId"];

            [self post:VKLongPollChatClearedNotification info:info];

        } else if (kind == 80) {
            [self post:VKLongPollCountersNotification info:nil];

        } else if (kind == 115 && update.count >= 2) {
            NSDictionary *info = [NSDictionary dictionaryWithObject:
                                  [NSNumber numberWithLongLong:
                                   [[update objectAtIndex:1] longLongValue]] forKey:@"peerId"];

            [self post:VKLongPollCallNotification info:info];

        } else if ((kind >= 61 && kind <= 64) && update.count >= 2) {
            long long peerId = [[update objectAtIndex:1] longLongValue];

            // У 61 приходит номер человека, у 62 и 63 — номер беседы
            // без приставки, у 64 — уже полный.
            if ((kind == 62 || kind == 63) && peerId < 2000000000) peerId += 2000000000;

            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            [info setObject:[NSNumber numberWithLongLong:peerId] forKey:@"peerId"];
            [info setObject:[NSNumber numberWithBool:(kind == 64)] forKey:@"voice"];

            [self post:VKLongPollTypingNotification info:info];

        } else {
#ifdef VK2U_DEBUG
            // В отладочной сборке видно, что ещё присылает сервер: по этим
            // строкам и решается, стоит ли разбирать вид дальше.
            NSLog(@"[VK2U/LongPoll] вид %ld без разбора: %@", (long)kind, update);
#endif
        }
    }
}

/// Уведомления рассылаются с главной очереди: их слушают экраны, а трогать
/// виды из фонового потока нельзя.
- (void)post:(NSString *)name info:(NSDictionary *)info {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:name
                                                            object:nil
                                                          userInfo:info];
    });
}

@end
