//
//  VKAuth.m
//

#import "VKAuth.h"
#import "VKApi.h"
#import "VKHttp.h"
#import "VKJson.h"
#import "VKSession.h"

/// Секрет приложения VK для Android. Лежит в открытом виде во всех клиентах
/// с этим идентификатором и секретом является только по названию: без него
/// анонимный токен не выдаётся.
static NSString *const VKAuthClientSecret = @"hHbZxrka2uZ6jB1inYsH";
static NSString *const VKAuthAppId = @"2274003";

/**
 * Версия API у методов, работающих с токенами.
 *
 * Общая для приложения — 5.131, и её полей этим методам не хватает:
 * на ней `auth.getExchangeToken` отвечает без обменного токена вовсе.
 * 5.272 — та, с которой ходит настоящее приложение (дампы vkk1.har
 * и vkmp3refresh.har).
 */
static NSString *const VKAuthTokenVersion = @"5.272";

/// Как часто спрашивать сервер, если он не сказал иначе. В дампе — три секунды.
static const NSTimeInterval VKAuthDefaultPollDelay = 3.0;

/// Сколько ждать подтверждения, если сервер не прислал срок годности кода.
static const NSTimeInterval VKAuthMaximumWait = 180.0;

/// Состояния кода из auth.getAuthCodeStatus: 1 — считан, ждём подтверждения;
/// 2 — подтверждён, вместе с ним приходит токен; 4 — кода нет или он протух.
static const NSInteger VKAuthStatusExpired = 4;

@implementation VKAuth {
    BOOL _cancelled;
    NSLock *_lock;
}

- (id)init {
    self = [super init];
    if (self) {
        _lock = [[NSLock alloc] init];
    }
    return self;
}

- (BOOL)isCancelled {
    [_lock lock];
    BOOL cancelled = _cancelled;
    [_lock unlock];
    return cancelled;
}

- (void)cancel {
    [_lock lock];
    _cancelled = YES;
    [_lock unlock];
}

#pragma mark - Разбор считанного

+ (NSString *)codeFromScannedText:(NSString *)text {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return nil;

    // Из ссылки берём значение q. Разбираем руками, а не через NSURL:
    // у ссылки вида qr.vk.com/w2a?q=… нужен один-единственный параметр,
    // а NSURLComponents появился только в iOS 7.
    NSRange marker = [trimmed rangeOfString:@"q=" options:NSBackwardsSearch];

    if (marker.location != NSNotFound) {
        NSString *tail = [trimmed substringFromIndex:marker.location + marker.length];
        NSRange end = [tail rangeOfString:@"&"];
        if (end.location != NSNotFound) tail = [tail substringToIndex:end.location];
        trimmed = tail;
    }

    // Код — шестнадцатеричная строка. Проверяем, чтобы не отправлять серверу
    // то, что человек случайно навёл на ценник в магазине.
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
                               @"0123456789abcdefABCDEF"];
    NSCharacterSet *others = [allowed invertedSet];

    if (trimmed.length < 16 || trimmed.length > 64) return nil;
    if ([trimmed rangeOfCharacterFromSet:others].location != NSNotFound) return nil;

    return [trimmed lowercaseString];
}

#pragma mark - Анонимный токен

/// Им подписываются оба следующих запроса: своего токена у нас ещё нет,
/// а без всякого сервер эти методы не принимает.
- (NSString *)anonymousTokenWithError:(NSError **)error {
    NSMutableDictionary *form = [NSMutableDictionary dictionary];
    [form setObject:[VKSession current].deviceId forKey:@"device_id"];
    [form setObject:[VKApi version] forKey:@"v"];
    [form setObject:VKAuthClientSecret forKey:@"client_secret"];
    [form setObject:@"1" forKey:@"https"];
    [form setObject:@"ru" forKey:@"lang"];
    [form setObject:VKAuthAppId forKey:@"app_id"];
    [form setObject:VKAuthAppId forKey:@"client_id"];

    NSHTTPURLResponse *response = nil;
    NSError *httpError = nil;
    NSData *data = [VKHttp postForm:form
                                 to:@"https://api.vk.ru/oauth/get_anonym_token"
                            headers:nil
                           response:&response
                              error:&httpError];

    if (data == nil) {
        if (error) *error = httpError;
        return nil;
    }

    id parsed = [VKApi parseJson:data error:error];
    if (![parsed isKindOfClass:[NSDictionary class]]) return nil;

    NSString *token = VKJsonString((NSDictionary *)parsed, @"token");

    if (token.length == 0) {
        NSLog(@"[VK2U/вход] анонимный токен не выдан: %@", parsed);
        if (error) *error = [VKApi errorWithCode:-3 message:@"сервер не выдал анонимный токен"];
        return nil;
    }

    return token;
}

#pragma mark - Весь вход целиком

- (void)startWithScannedCode:(NSString *)scanned
                   onWaiting:(void (^)(void))onWaiting
                    onFinish:(void (^)(BOOL signedIn, NSError *error))onFinish {
    NSString *code = [[self class] codeFromScannedText:scanned];

    if (code == nil) {
        NSError *error = [VKApi errorWithCode:-7
                                      message:@"Это не код входа ВКонтакте"];
        [self finish:onFinish signedIn:NO error:error];
        return;
    }

    [_lock lock];
    _cancelled = NO;
    [_lock unlock];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;

        NSString *anonymous = [self anonymousTokenWithError:&error];
        if (anonymous == nil) {
            [self finish:onFinish signedIn:NO error:error];
            return;
        }

        if ([self isCancelled]) return;

        NSDictionary *params = [NSDictionary dictionaryWithObject:code forKey:@"auth_code"];

        // Сообщаем серверу, что код считан. Ответ — состояние 1 и то,
        // как часто спрашивать дальше.
        id registered = [[VKApi shared] callSync:@"auth.setAuthCodeStatus"
                                          params:params
                                          bearer:anonymous
                                           error:&error];

        if (![registered isKindOfClass:[NSDictionary class]]) {
            // Самая частая беда — просроченный код: браузер показывает
            // его минуты три. Говорим об этом прямо, а не «ошибка 10».
            if (error != nil && error.code == 10) {
                error = [VKApi errorWithCode:VKAuthStatusExpired
                                     message:@"Код уже не действует — обновите его в браузере"];
            }
            [self finish:onFinish signedIn:NO error:error];
            return;
        }

        NSDictionary *state = (NSDictionary *)registered;

        NSTimeInterval delay = VKJsonDouble(state, @"polling_delay");
        if (delay < 1.0) delay = VKAuthDefaultPollDelay;

        // expires_in здесь — не длительность, а момент времени.
        double expiresAt = VKJsonDouble(state, @"expires_in");
        NSDate *deadline = expiresAt > 1000000000.0
            ? [NSDate dateWithTimeIntervalSince1970:expiresAt]
            : [NSDate dateWithTimeIntervalSinceNow:VKAuthMaximumWait];

        NSLog(@"[VK2U/вход] код принят, состояние %ld, спрашивать раз в %.0f с",
              (long)VKJsonInteger(state, @"status"), delay);

        if (onWaiting != nil) {
            dispatch_async(dispatch_get_main_queue(), ^{ onWaiting(); });
        }

        // --- ожидание подтверждения в браузере ---

        while (![self isCancelled]) {
            [NSThread sleepForTimeInterval:delay];
            if ([self isCancelled]) return;

            NSError *pollError = nil;
            id answer = [[VKApi shared] callSync:@"auth.getAuthCodeStatus"
                                          params:params
                                          bearer:anonymous
                                           error:&pollError];

            if ([answer isKindOfClass:[NSDictionary class]]) {
                NSDictionary *status = (NSDictionary *)answer;
                NSString *token = VKJsonString(status, @"access_token");

                if (token.length > 0) {
                    long long userId = VKJsonLongLong(status, @"user_id");

                    dispatch_async(dispatch_get_main_queue(), ^{
                        [[VKSession current] signInWithToken:token userId:userId];

                        // Сразу берём обменный токен: им вход продлится,
                        // когда этот протухнет, — без второго QR-кода.
                        [VKAuth fetchExchangeToken];
                    });

                    [self finish:onFinish signedIn:YES error:nil];
                    return;
                }

                if (VKJsonInteger(status, @"status") == VKAuthStatusExpired) {
                    [self finish:onFinish
                        signedIn:NO
                           error:[VKApi errorWithCode:VKAuthStatusExpired
                                              message:@"Код перестал действовать — "
                                                       "обновите его в браузере"]];
                    return;
                }
            } else if (pollError != nil) {
                // Одиночный отказ на опросе — обычное дело: сеть моргнула,
                // код от этого не пропал. Прекращаем только тогда, когда
                // сервер сказал что-то определённое про сам код.
                NSLog(@"[VK2U/вход] опрос не удался: %@", pollError.localizedDescription);

                if ([pollError.domain isEqualToString:VKApiErrorDomain]
                    && pollError.code > 0
                    && pollError.code != VKApiErrorTooManyRequests) {
                    [self finish:onFinish signedIn:NO error:pollError];
                    return;
                }
            }

            if ([[NSDate date] compare:deadline] != NSOrderedAscending) {
                [self finish:onFinish
                    signedIn:NO
                       error:[VKApi errorWithCode:VKAuthStatusExpired
                                          message:@"Время вышло — обновите код в браузере"]];
                return;
            }
        }
    });
}

- (void)finish:(void (^)(BOOL signedIn, NSError *error))onFinish
      signedIn:(BOOL)signedIn
         error:(NSError *)error {
    if (onFinish == nil) return;
    if ([self isCancelled]) return;

    dispatch_async(dispatch_get_main_queue(), ^{ onFinish(signedIn, error); });
}

/**
 * Квитанция, которой приложение для Android представляется при обновлении
 * токена: это его метка в службе push-уведомлений Google.
 *
 * Своей у нас нет и быть не может — push-уведомлений без сертификата
 * разработчика не получить. Взята из vk4me-client, где она лежит открытой
 * строкой в VKConstants (staticRefreshToken, Android). Для сервера это
 * просто строка, которую он сверяет с видом клиента; на чужой аккаунт
 * она прав не даёт.
 */
static NSString *const VKAuthReceipt =
    @"1rEw:APA91bFiaESDgQwk6GRoPKusaxRrNiyOkWn1zPdcYj9gMB9O-gE2kbAFHv1t1N9sE8aTRK"
     "-HqiR4ytjiGEMCLnJirXMU2_4Dl6l5Wp3ZYBFRG3XhfdW9LzNCONy2NSuGjJdoSwo6fcE-";

/// Версия API, при которой ВКонтакте ещё отдаёт музыку прямыми ссылками.
/// Число не наше: так помечено в vk4me-client — «5.90 — last mp3 version».
static NSString *const VKAuthAudioVersion = @"5.90";

#pragma mark - Продление входа

/**
 * Обменный токен: берём и запоминаем.
 *
 * Ответ устроен так (видно в дампе):
 *
 *   {"response":{"users_exchange_tokens":[
 *      {"common_token":"vk1.a.…","profile_type":0,"user_id":310674350}]}}
 *
 * Токен долгоживущий, и по нему сервер отдаёт новый токен доступа,
 * не спрашивая ни пароля, ни подтверждения в браузере.
 */
/**
 * Сколько он живёт и когда его брать — по дампам.
 *
 * vkk2.har (13.09): вход, и сразу за ним — единственный за весь дамп
 * вызов getExchangeToken; в ответе common_token `vk1.a.XJek3Vi-…`.
 *
 * vkmp3refresh.har (22.09, девять дней спустя): приложение запускается
 * с протухшим токеном и сразу зовёт auth.refreshTokens — с тем самым
 * `vk1.a.XJek3Vi-…`. getExchangeToken нет ни до, ни после: ни при
 * запуске, ни после продления. Ответ на продление нового обменного
 * токена не несёт — значит, прежний остаётся в деле.
 *
 * Раньше мы брали его при каждом запуске, после каждого продления,
 * после обновления токена для музыки и раз в час при выходе из фона.
 * Ничего из этого настоящее приложение не делает.
 */
static BOOL gExchangeInFlight = NO;

/// Обновлялся ли токен для музыки в этом запуске (см. refreshAudioToken).
static BOOL gAudioRefreshed = NO;

+ (void)ensureExchangeToken {
    if (![[VKSession current] isAuthorized]) return;
    if ([VKSession current].exchangeToken.length > 0) return;

    NSLog(@"[VK2U/вход] обменного токена нет — беру");
    [self fetchExchangeToken];
}

+ (void)fetchExchangeToken {
    if (![[VKSession current] isAuthorized]) return;

    // Запуск и выход из фона могут попросить одновременно — второй
    // запрос в пути ничего не добавит.
    @synchronized (self) {
        if (gExchangeInFlight) return;
        gExchangeInFlight = YES;
    }

    /*
      * Параметры — как у настоящего приложения (дамп vkk1.har).
      *
      * `create_common_token` здесь главный: без него сервер отвечает
      * пустым списком, и обменного токена у нас не появлялось вовсе —
      * в журнале это было «в ответе нет обменного токена», а следом
      * «продлевать нечем». Версия тоже своя: на общей для приложения
      * 5.131 этих полей ещё нет.
      */
    NSDictionary *params = [NSDictionary dictionaryWithObjectsAndKeys:
                            @"1", @"create_common_token",
                            @"0", @"create_tier_tokens",
                            VKAuthTokenVersion, @"v",
                            nil];

    [[VKApi shared] call:@"auth.getExchangeToken"
                  params:params
              completion:^(id response, NSError *error) {
        @synchronized ([VKAuth class]) { gExchangeInFlight = NO; }

        if (error != nil) {
            NSLog(@"[VK2U/вход] обменный токен не выдан: %@", [VKApi describeError:error]);
            return;
        }

        NSArray *tokens = VKJsonArray(response, @"users_exchange_tokens");
        NSString *token = VKJsonString(VKJsonDictionaryAt(tokens, 0), @"common_token");

        if (token.length == 0) {
            NSLog(@"[VK2U/вход] в ответе нет обменного токена");
            return;
        }

        [VKSession current].exchangeToken = token;
        NSLog(@"[VK2U/вход] обменный токен сохранён");
    }];
}

/**
 * Продление входа без QR-кода.
 *
 * Делается ровно так, как это делает приложение для Android (дамп
 * vkmp3refresh.har): метод `auth.refreshTokens`, а в нём обменный токен,
 * добытый заранее через `auth.getExchangeToken`.
 *
 * Отдельного внимания стоит `initiator=expired_token`: этим полем
 * приложение объясняет серверу, почему просит новый токен. Мы просим
 * по той же причине и только по ней — продление затевается лишь тогда,
 * когда прежний токен и правда протух (см. isExpiredTokenError:
 * в VKApi.h).
 *
 * Ответ приходит в необычном виде: не один токен, а список «успехов»
 * и список «ошибок» — метод умеет продлевать сразу несколько аккаунтов.
 * У нас аккаунт один, и берётся он по индексу ноль, тому самому, что
 * ушёл в `active_index`.
 *
 * Синхронный: продление случается посреди чужого запроса, который ждёт
 * ответа, и повторять его надо уже со свежим токеном.
 */
+ (VKRenew)renewAccessToken {
    NSString *exchange = [VKSession current].exchangeToken;

    if (exchange.length == 0) {
        NSLog(@"[VK2U/вход] продлевать нечем: обменного токена нет");
        return VKRenewRefused;
    }

    NSDictionary *params = [NSDictionary dictionaryWithObjectsAndKeys:
                            exchange, @"exchange_tokens",
                            @"expired_token", @"initiator",
                            @"0", @"active_index",
                            @"all", @"scope",
                            VKAuthAppId, @"client_id",
                            VKAuthClientSecret, @"client_secret",
                            VKAuthTokenVersion, @"v",
                            nil];

    /*
     * Без токена доступа — как в дампе.
     *
     * Протухший токен в запросе всё и губил: сервер проверяет его первым
     * и отвечает 1117 «Access token has expired», не дойдя до обменного.
     * Мы честно продлевались, получали отказ и выходили из аккаунта —
     * ровно через три часа после входа (журнал vk2u(5).log, дамп
     * vkmp3dmp1.har). У приложения для Android в этом запросе нет
     * ни access_token, ни device_id (vkmp3refresh.har).
     */
    NSError *error = nil;
    id response = [[VKApi shared] callSyncWithoutToken:@"auth.refreshTokens"
                                                params:params
                                                 error:&error];

    if (![response isKindOfClass:[NSDictionary class]]) {
        /*
         * Отказ отказу рознь.
         *
         * Свои коды у нас отрицательные: -1 «сеть недоступна» и «пустой
         * ответ», -2 «ответ не разобрался». Это не решение сервера,
         * а оборванная связь, и выходить из аккаунта по такому нельзя:
         * в метро и в лифте вход слетал бы сам собой.
         *
         * Положительный код — это уже ответ ВКонтакте, и он окончательный.
         */
        BOOL heard = (error != nil)
            && [error.domain isEqualToString:VKApiErrorDomain]
            && error.code > 0;

        NSLog(@"[VK2U/вход] продление не вышло (%@): %@",
              heard ? @"отказ сервера" : @"не дозвонились",
              error != nil ? [VKApi describeError:error] : @"пустой ответ");

        return heard ? VKRenewRefused : VKRenewNoAnswer;
    }

    NSArray *failures = VKJsonArray(response, @"errors");
    if (failures.count > 0) {
        NSLog(@"[VK2U/вход] сервер отказал в продлении: %@",
              [failures objectAtIndex:0]);
        return VKRenewRefused;
    }

    NSDictionary *first = VKJsonDictionaryAt(VKJsonArray(response, @"success"), 0);

    // Аккаунт заблокирован — продлевать нечего, и молчать об этом нельзя.
    if (VKJsonBool(first, @"banned")) {
        NSLog(@"[VK2U/вход] аккаунт заблокирован");
        return VKRenewRefused;
    }

    NSDictionary *access = VKJsonDictionary(first, @"access_token");
    NSString *fresh = VKJsonString(access, @"token");

    if (fresh.length == 0) {
        NSLog(@"[VK2U/вход] в ответе на продление нет токена");
        return VKRenewRefused;
    }

    [[VKSession current] replaceAccessToken:fresh];

    NSInteger lives = VKJsonInteger(access, @"expires_in");
    NSLog(@"[VK2U/вход] вход продлён без QR-кода, токен жив %ld мин",
          (long)(lives / 60));

    // Обменный токен после продления не трогаем: настоящее приложение
    // его не перебирает, и ответ нового не несёт (vkmp3refresh.har).

    // Токен новый, «обновлённым» для музыки он ещё не был. Сбрасываем
    // признак, чтобы список музыки мог обновить его сам, увидев
    // плейлист вместо mp3: при запуске обновление пробовалось ещё
    // на протухшем токене и, конечно, не вышло.
    gAudioRefreshed = NO;

    return VKRenewDone;
}


+ (BOOL)audioTokenRefreshed { return gAudioRefreshed; }

+ (BOOL)refreshAudioToken {
    if (![[VKSession current] isAuthorized]) return NO;

    gAudioRefreshed = YES;   // и при неудаче: второй заход даст то же самое

    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:VKAuthReceipt forKey:@"receipt"];
    [params setObject:VKAuthAudioVersion forKey:@"v"];

    NSError *error = nil;
    id response = [[VKApi shared] callSync:@"auth.refreshToken" params:params error:&error];

    NSString *fresh = VKJsonString(response, @"token");

    if (fresh.length == 0) {
        NSLog(@"[VK2U/вход] обновление токена не вышло: %@",
              error != nil ? [VKApi describeError:error] : @"в ответе нет токена");
        return NO;
    }

    [[VKSession current] replaceAccessToken:fresh];
    NSLog(@"[VK2U/вход] токен обновлён — музыка может пойти прямыми ссылками");

    return YES;
}

@end
