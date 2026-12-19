//
//  VKApi.m
//

#import "VKApi.h"
#import "VKHttp.h"
#import "VKSession.h"
#import "VKAuth.h"

NSString *const VKApiErrorDomain = @"ru.computershik.vk2u.api";

static NSString *const VKApiHost = @"https://api.vk.ru/method/";

/// Идентификатор приложения VK для Android. Он же в дампе, и другого у нас
/// быть не может: вход по QR-коду работает только для клиентов, которым
/// сервер этот вход разрешает.
static NSString *const VKApiAppId = @"2274003";

/// Не больше трёх запросов в секунду на токен — это ограничение самого VK
/// (ошибка 6). Очередь последовательная, и между началами выдерживается
/// треть секунды: так ошибка не возникает вовсе, а не ловится постфактум.
static const NSTimeInterval VKApiMinimumInterval = 0.34;

@implementation VKApi {
    dispatch_queue_t _queue;
    NSDate *_lastCall;
    NSLock *_paceLock;
}

+ (VKApi *)shared {
    static VKApi *api = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ api = [[VKApi alloc] init]; });
    return api;
}

- (id)init {
    self = [super init];
    if (self) {
        // Очередь одна и последовательная намеренно. Дело не только
        // в ограничении сервера: на iPhone 4 два одновременных рукопожатия
        // TLS отнимают больше времени, чем два запроса подряд по живому
        // соединению из пула VKHttp.
        _queue = dispatch_queue_create("ru.computershik.vk2u.api", DISPATCH_QUEUE_SERIAL);
        _paceLock = [[NSLock alloc] init];
    }
    return self;
}

+ (NSString *)version {
    return @"5.131";
}

#ifdef VK2U_DEBUG

/**
 * Ответ сервера целиком — в журнал. Только в отладочной сборке.
 *
 * Нужно, когда у человека не грузится то, что у всех грузится: по
 * «в ленте пока пусто» не сказать ничего, а по ответу видно всё —
 * и ошибка, и пустой список, и незнакомое поле, из-за которого разбор
 * выбрасывает записи.
 *
 * Пишется кусками: NSLog длинную строку обрезает, а ответ ленты — это
 * сотни килобайт. Куски нарезаются по границам символов, иначе на стыке
 * ломалась бы кириллица, и собираются обратно простой склейкой —
 * в каждой строке номер куска.
 *
 * В обычной сборке этого нет вовсе: в ответе лежит вся лента человека,
 * и такому в файле не место (см. VKLog.h).
 */
static const NSUInteger VKApiDumpChunk = 900;

/**
 * Чьи ответы выписывать целиком.
 *
 * Не все подряд: ответ ленты — сотни килобайт, и вывод всего, что ходит
 * по сети, забил бы журнал за минуту, а искать в нём пришлось бы ровно
 * эту ленту. Список правится здесь одной строкой.
 *
 * Сверх списка целиком выписывается любой ответ, на котором запрос
 * не сложился, — там ответ и есть ответ на вопрос «почему».
 */
static BOOL VKApiDumpsAnswer(NSString *method) {
    return [method hasPrefix:@"newsfeed."];
}

+ (void)dumpAnswer:(NSData *)data method:(NSString *)method status:(NSInteger)status {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];

    // Не UTF-8 — значит, отвечал не ВКонтакте: страница-заглушка узла
    // связи, перехватчик, что угодно. Такое тоже надо увидеть, пусть
    // и побайтно.
    if (text == nil) {
        text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    }

    if (text == nil) {
        NSLog(@"[VK2U/дамп] %@ — %lu Б, прочитать нечем",
              method, (unsigned long)data.length);
        return;
    }

    NSLog(@"[VK2U/дамп] %@ — начало, код %ld, %lu Б",
          method, (long)status, (unsigned long)data.length);

    NSUInteger cursor = 0;
    NSUInteger number = 0;

    while (cursor < text.length) {
        NSUInteger length = MIN(VKApiDumpChunk, text.length - cursor);

        // Граница куска — только по целым символам: иначе половина буквы
        // уедет в одну строку журнала, половина в другую, и склеить
        // обратно не выйдет.
        NSRange piece = [text rangeOfComposedCharacterSequencesForRange:
                         NSMakeRange(cursor, length)];

        NSLog(@"[VK2U/дамп] %@ %lu: %@", method, (unsigned long)(++number),
              [text substringWithRange:piece]);

        cursor = piece.location + piece.length;
    }

    NSLog(@"[VK2U/дамп] %@ — конец, кусков %lu", method, (unsigned long)number);
}

/// Что ушло на сервер. Токен не показывается целиком: журнал уходит
/// с устройства, а по токену открывается весь аккаунт.
+ (void)dumpRequest:(NSDictionary *)form method:(NSString *)method {
    NSMutableString *line = [NSMutableString string];

    for (NSString *key in form) {
        NSString *value = [[form objectForKey:key] description];

        if ([key isEqualToString:@"access_token"]) {
            value = value.length > 8
                ? [[value substringToIndex:4] stringByAppendingString:@"…"]
                : @"…";
        }

        [line appendFormat:@"%@%@=%@", line.length > 0 ? @", " : @"", key, value];
    }

    NSLog(@"[VK2U/дамп-запрос] %@: %@", method, line);
}

#endif  // VK2U_DEBUG

#pragma mark - Разбор ответа

+ (id)parseJson:(NSData *)data error:(NSError **)error {
    if (data.length == 0) {
        if (error) *error = [self errorWithCode:-1 message:@"пустой ответ сервера"];
        return nil;
    }

    NSError *jsonError = nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];

    if (parsed == nil) {
        // Ответ не-JSON почти всегда означает страницу с ошибкой от
        // промежуточного узла — в журнал уходит её начало, по нему видно,
        // кто вмешался.
        NSString *head = [[NSString alloc] initWithData:
                          [data subdataWithRange:NSMakeRange(0, MIN((NSUInteger)200, data.length))]
                                                encoding:NSUTF8StringEncoding];
        NSLog(@"[VK2U/API] не разобрался ответ: %@", head);

        if (error) *error = [self errorWithCode:-2 message:@"сервер ответил не по-нашему"];
        return nil;
    }

    return parsed;
}

+ (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message {
    NSDictionary *info = [NSDictionary dictionaryWithObject:message
                                                     forKey:NSLocalizedDescriptionKey];
    return [NSError errorWithDomain:VKApiErrorDomain code:code userInfo:info];
}

+ (NSString *)describeError:(NSError *)error {
    if (error == nil) return @"";

    if ([error.domain isEqualToString:VKApiErrorDomain]) {
        switch (error.code) {
            case VKApiErrorAuthFailed:
                return @"Вход устарел — нужно войти заново";
            case VKApiErrorTooManyRequests:
                return @"Слишком часто — попробуйте ещё раз";
            case VKApiErrorCaptcha:
                return @"ВКонтакте просит капчу, а показать её здесь нечем";
            case VKApiErrorAccessDenied:
                return @"Доступ к этому закрыт";
            default:
                break;
        }
    }

    return error.localizedDescription.length > 0
        ? error.localizedDescription
        : @"Не получилось связаться с сервером";
}

+ (BOOL)isExpiredTokenError:(NSError *)error {
    if (error == nil) return NO;
    if (![error.domain isEqualToString:VKApiErrorDomain]) return NO;
    if (error.code != VKApiErrorAuthFailed) return NO;

    NSString *text = [error.localizedDescription lowercaseString];

    return [text rangeOfString:@"expired"].location != NSNotFound;
}

#pragma mark - Вызов

- (NSMutableDictionary *)commonParamsWithToken:(BOOL)withToken {
    return [self commonParamsWithToken:withToken device:YES];
}

- (NSMutableDictionary *)commonParamsWithToken:(BOOL)withToken device:(BOOL)withDevice {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];

    [params setObject:[VKApi version] forKey:@"v"];
    [params setObject:@"1" forKey:@"https"];
    [params setObject:@"ru" forKey:@"lang"];
    [params setObject:VKApiAppId forKey:@"api_id"];
    if (withDevice) [params setObject:[VKSession current].deviceId forKey:@"device_id"];

    if (withToken) {
        NSString *token = [VKSession current].accessToken;
        if (token.length > 0) [params setObject:token forKey:@"access_token"];
    }

    return params;
}

/// Выдержка между запросами. Считается по началу предыдущего, а не по концу:
/// ограничение сервера — «три запроса в секунду», а не «три ответа».
- (void)pace {
    [_paceLock lock];

    if (_lastCall != nil) {
        NSTimeInterval since = -[_lastCall timeIntervalSinceNow];
        if (since < VKApiMinimumInterval) {
            [NSThread sleepForTimeInterval:VKApiMinimumInterval - since];
        }
    }
    _lastCall = [NSDate date];

    [_paceLock unlock];
}

- (id)callSync:(NSString *)method params:(NSDictionary *)params error:(NSError **)error {
    return [self callSync:method params:params bearer:nil anonymous:NO error:error];
}

- (id)callSyncWithoutToken:(NSString *)method
                    params:(NSDictionary *)params
                     error:(NSError **)error {
    return [self callSync:method params:params bearer:nil anonymous:YES error:error];
}

- (id)callSync:(NSString *)method
        params:(NSDictionary *)params
        bearer:(NSString *)bearer
         error:(NSError **)error {
    return [self callSync:method params:params bearer:bearer anonymous:NO error:error];
}

/// `anonymous` — ни токена, ни опознавателя устройства (см.
/// callSyncWithoutToken: в VKApi.h).
- (id)callSync:(NSString *)method
        params:(NSDictionary *)params
        bearer:(NSString *)bearer
     anonymous:(BOOL)anonymous
         error:(NSError **)error {
    [self pace];

    NSMutableDictionary *form = [self commonParamsWithToken:(bearer == nil && !anonymous)
                                                     device:!anonymous];
    for (NSString *key in params) {
        id value = [params objectForKey:key];
        if (value != nil) [form setObject:value forKey:key];
    }

    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    if (bearer.length > 0) {
        [headers setObject:[@"Bearer " stringByAppendingString:bearer]
                    forKey:@"Authorization"];
    }
    // Тот же заголовок, что у настоящего приложения: без него часть методов
    // отвечает по-старому, с другим набором полей.
    [headers setObject:@"new" forKey:@"X-VK-Android-Client"];

    NSString *url = [VKApiHost stringByAppendingString:method];

#ifdef VK2U_DEBUG
    if (VKApiDumpsAnswer(method)) [VKApi dumpRequest:form method:method];
#endif

    NSHTTPURLResponse *response = nil;
    NSError *httpError = nil;
    NSData *data = [VKHttp postForm:form to:url headers:headers
                           response:&response error:&httpError];

    if (data == nil) {
        NSLog(@"[VK2U/API] %@ — %@", method, httpError.localizedDescription);
        if (error) *error = httpError != nil ? httpError
            : [VKApi errorWithCode:-1 message:@"сеть недоступна"];
        return nil;
    }

#ifdef VK2U_DEBUG
    BOOL dumped = VKApiDumpsAnswer(method);
    if (dumped) [VKApi dumpAnswer:data method:method status:response.statusCode];

    // Всё, что не сложилось, выписывается целиком независимо от списка:
    // именно в этом ответе и лежит причина.
    #define VK_DUMP_ON_FAILURE() \
        do { \
            if (!dumped) { \
                [VKApi dumpAnswer:data method:method status:response.statusCode]; \
                dumped = YES; \
            } \
        } while (0)
#else
    #define VK_DUMP_ON_FAILURE() do { } while (0)
#endif

    NSError *parseError = nil;
    id parsed = [VKApi parseJson:data error:&parseError];
    if (parsed == nil) {
        VK_DUMP_ON_FAILURE();
        if (error) *error = parseError;
        return nil;
    }

    if (![parsed isKindOfClass:[NSDictionary class]]) {
        VK_DUMP_ON_FAILURE();
        if (error) *error = [VKApi errorWithCode:-2 message:@"неожиданный вид ответа"];
        return nil;
    }

    NSDictionary *body = (NSDictionary *)parsed;
    NSDictionary *apiError = [body objectForKey:@"error"];

    if ([apiError isKindOfClass:[NSDictionary class]]) {
        NSInteger code = [[apiError objectForKey:@"error_code"] integerValue];
        NSString *message = [apiError objectForKey:@"error_msg"];
        if (message.length == 0) message = @"неизвестная ошибка";

        NSLog(@"[VK2U/API] %@ — ошибка %ld: %@", method, (long)code, message);

        VK_DUMP_ON_FAILURE();

        if (error) *error = [VKApi errorWithCode:code message:message];
        return nil;
    }

    id result = [body objectForKey:@"response"];
    if (result == nil) {
        VK_DUMP_ON_FAILURE();
        if (error) *error = [VKApi errorWithCode:-2 message:@"в ответе нет содержимого"];
        return nil;
    }

#undef VK_DUMP_ON_FAILURE

    return result;
}

- (void)call:(NSString *)method
      params:(NSDictionary *)params
  completion:(VKApiHandler)completion {
    dispatch_async(_queue, ^{
        NSError *error = nil;
        id response = [self callSync:method params:params error:&error];

        // Ошибка «слишком часто» — единственная, которую имеет смысл
        // повторить самому: она означает не отказ, а спешку.
        if (response == nil && error != nil
            && [error.domain isEqualToString:VKApiErrorDomain]
            && error.code == VKApiErrorTooManyRequests) {
            [NSThread sleepForTimeInterval:1.0];
            error = nil;
            response = [self callSync:method params:params error:&error];
        }

        /*
         * Протухший токен — ещё не конец сессии.
         *
         * Сперва пробуем продлить вход обменным токеном (см. VKAuth):
         * он живёт дольше и меняется на свежий без QR-кода. Получилось —
         * повторяем запрос, и для экрана ничего не случилось. Не вышло —
         * тогда это и правда конец, и сообщать надо всему приложению
         * сразу, иначе каждый экран покажет свою ошибку.
         */
        /*
         * Методы входа разбираются со своими бедами сами.
         *
         * auth.getExchangeToken на мёртвой сессии отвечает той же
         * ошибкой 5, и попытка продлиться ею же уводила бы в круг:
         * продление просит обменный токен, обменный токен просит
         * продления. А выход к этому времени уже случился — тем самым
         * запросом, который и обнаружил, что токен мёртв.
         */
        BOOL ownAffair = [method hasPrefix:@"auth."];

        if (!ownAffair && response == nil && error != nil
            && [error.domain isEqualToString:VKApiErrorDomain]
            && error.code == VKApiErrorAuthFailed) {

            /*
              * Продлеваться пробуем на любую пятую ошибку, а решает сервер.
              *
              * Раньше продление затевалось только тогда, когда в тексте
              * ошибки стояло «expired». Текстов у пятой ошибки несколько,
              * и слова этого в них чаще нет:
              *
              *   User authorization failed: invalid access_token (4).
              *   User authorization failed: access_token was given
              *       to another ip address.
              *
              * Второй приходит от смены сети — переключились с Wi-Fi
              * на мобильный, включили или выключили VPN, — и вход
              * от этого слетал, хотя продлить его было можно.
              *
              * Различать эти случаи по тексту незачем: у нас есть
              * обменный токен, и на мёртвой сессии сервер сам откажет
              * в продлении. Отказ — вот тогда и выходим.
              */
            NSLog(@"[VK2U/вход] запрос %@ отвергнут: %@ (%@)", method,
                  error.localizedDescription,
                  [VKApi isExpiredTokenError:error] ? @"по сроку" : @"иная причина");

            VKRenew renewed = [VKAuth renewAccessToken];

            if (renewed == VKRenewDone) {
                error = nil;
                response = [self callSync:method params:params error:&error];
            }

            /*
             * Выходим только на отказе сервера.
             *
             * Не дозвонились — сессия ни при чём: её отнимет оборванная
             * связь, а не ВКонтакте. Экран покажет ошибку, а следующая
             * попытка случится сама собой.
             */
            if (response == nil && renewed == VKRenewRefused) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [[VKSession current] signOut];
                });
            }
        }

        if (completion == nil) return;

        dispatch_async(dispatch_get_main_queue(), ^{
            completion(response, error);
        });
    });
}

@end
