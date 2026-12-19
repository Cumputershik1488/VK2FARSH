//
//  VKHttp.m
//

#import "VKHttp.h"
#import "VKTls.h"
#import "VKSettings.h"
#import "VKDevice.h"

static NSString *const VKHttpErrorDomain = @"ru.computershik.vk2u.http";

static const NSTimeInterval VKHttpTimeout = 30.0;
static const NSUInteger VKHttpMaxRedirects = 5;
static const NSUInteger VKHttpMaxBody = 64 * 1024 * 1024;   // страховка от бесконечного ответа

/// Сколько соединение ждёт следующего запроса, прежде чем его закрыть.
/// Больше держать бессмысленно: сервер закрывает раньше нас, и мы получаем
/// только лишнюю попытку с повтором.
/// Сколько держим соединение открытым без дела.
///
/// Минута, а не двадцать секунд: раздача картинок у ВКонтакте размазана
/// по десяткам узлов (sun9-25, sun1-86, sun7-14 и так далее), и к одному
/// и тому же узел возвращаются с большим разбросом — за двадцать секунд
/// соединение успевало протухнуть чаще, чем пригодиться. Если сервер
/// закроет его первым, запрос это заметит и повторится с новым
/// (см. sendSynchronousRequest:).
static const NSTimeInterval VKHttpKeepAlive = 60.0;

static NSError *VKHttpError(NSInteger code, NSString *text) {
    NSDictionary *info = [NSDictionary dictionaryWithObject:text
                                                     forKey:NSLocalizedDescriptionKey];
    return [NSError errorWithDomain:VKHttpErrorDomain code:code userInfo:info];
}

#pragma mark - Пул соединений

@interface VKHttpIdleConnection : NSObject
@property (nonatomic, strong) VKTls *tls;
@property (nonatomic, strong) NSDate *since;
@end

@implementation VKHttpIdleConnection
@end

static NSMutableDictionary *VKHttpPool(void) {
    static NSMutableDictionary *pool = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ pool = [[NSMutableDictionary alloc] init]; });
    return pool;
}

static NSLock *VKHttpPoolLock(void) {
    static NSLock *lock = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [[NSLock alloc] init]; });
    return lock;
}

static VKTls *VKHttpTakeConnection(NSString *key) {
    NSLock *lock = VKHttpPoolLock();
    [lock lock];

    NSMutableArray *waiting = [VKHttpPool() objectForKey:key];
    VKTls *found = nil;

    while (waiting.count > 0) {
        VKHttpIdleConnection *idle = [waiting lastObject];
        [waiting removeLastObject];

        // Просроченные закрываем, не пытаясь использовать: сервер их
        // наверняка уже закрыл со своей стороны.
        if (-[idle.since timeIntervalSinceNow] > VKHttpKeepAlive) {
            [idle.tls close];
            continue;
        }

        found = idle.tls;
        break;
    }

    [lock unlock];
    return found;
}

/**
 * Сколько всего соединений держим открытыми без дела.
 *
 * Предел общий, а не по узлу, и это важнее, чем кажется. Раздача картинок
 * у ВКонтакте размазана по десяткам имён, у видео свои узлы, и с пределом
 * «четыре на узел» открытых сокетов набиралось под две сотни. В iOS
 * на процесс их отпущено 256 — и приложение упиралось в потолок:
 * переставал слушать наш сервер раздачи (в журнале «accept оборвался:
 * Bad file descriptor»), а следом отваливались и музыка, и длинный опрос.
 */
static const NSUInteger VKHttpIdleLimit = 8;

/// Закрыть всё просроченное и лишнее. Звать с уже взятым замком.
static void VKHttpPrunePool(void) {
    NSMutableDictionary *pool = VKHttpPool();
    NSDate *now = [NSDate date];

    VKHttpIdleConnection *oldest = nil;
    NSString *oldestKey = nil;
    NSUInteger total = 0;

    // Просроченные закрываем у всех узлов сразу. Раньше это делалось
    // только у того узла, за которым пришли, — и соединения к узлу,
    // куда больше не возвращались, жили до конца работы приложения.
    for (NSString *host in [pool allKeys]) {
        NSMutableArray *waiting = [pool objectForKey:host];

        for (NSInteger i = (NSInteger)waiting.count - 1; i >= 0; i--) {
            VKHttpIdleConnection *idle = [waiting objectAtIndex:(NSUInteger)i];

            if ([now timeIntervalSinceDate:idle.since] > VKHttpKeepAlive) {
                [idle.tls close];
                [waiting removeObjectAtIndex:(NSUInteger)i];
                continue;
            }

            total++;

            if (oldest == nil || [idle.since compare:oldest.since] == NSOrderedAscending) {
                oldest = idle;
                oldestKey = host;
            }
        }

        if (waiting.count == 0) [pool removeObjectForKey:host];
    }

    // Всё ещё больше предела — выбрасываем самое старое, пока не станет
    // впору. Одно лишнее рукопожатие дешевле исчерпанных дескрипторов.
    while (total > VKHttpIdleLimit && oldest != nil) {
        NSMutableArray *waiting = [pool objectForKey:oldestKey];
        [oldest.tls close];
        [waiting removeObject:oldest];
        if (waiting.count == 0) [pool removeObjectForKey:oldestKey];

        total--;
        oldest = nil;

        for (NSString *host in pool) {
            NSMutableArray *others = [pool objectForKey:host];

            for (NSUInteger i = 0; i < others.count; i++) {
                VKHttpIdleConnection *idle = [others objectAtIndex:i];

                if (oldest == nil || [idle.since compare:oldest.since] == NSOrderedAscending) {
                    oldest = idle;
                    oldestKey = host;
                }
            }
        }
    }
}

static void VKHttpReturnConnection(NSString *key, VKTls *tls) {
    VKHttpIdleConnection *idle = [[VKHttpIdleConnection alloc] init];
    idle.tls = tls;
    idle.since = [NSDate date];

    NSLock *lock = VKHttpPoolLock();
    [lock lock];

    NSMutableArray *waiting = [VKHttpPool() objectForKey:key];
    if (waiting == nil) {
        waiting = [NSMutableArray array];
        [VKHttpPool() setObject:waiting forKey:key];
    }

    // Больше четырёх на узел не держим: картинки грузятся в несколько
    // потоков, но десятки открытых сокетов не нужны никому.
    if (waiting.count >= 4) {
        [((VKHttpIdleConnection *)[waiting objectAtIndex:0]).tls close];
        [waiting removeObjectAtIndex:0];
    }

    [waiting addObject:idle];

    // И общий предел заодно: узлов много, и «по четыре на каждый»
    // складывается в сотни сокетов.
    VKHttpPrunePool();

    [lock unlock];
}

#pragma mark - Чтение ответа

/// Заголовки: читаем, пока не встретится пустая строка. Всё, что прочлось
/// после неё, — уже начало тела, и его надо не потерять.
static NSString *VKHttpReadHead(VKTls *tls, NSMutableData *tail, NSError **error) {
    NSMutableData *head = [NSMutableData data];
    uint8_t buffer[4096];

    NSData *separator = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];

    while (1) {
        NSInteger got = [tls readBytes:buffer maxLength:sizeof(buffer) error:error];
        if (got == VKTlsReadTimedOut) continue;
        if (got < 0) return nil;

        if (got == 0) {
            if (error) *error = VKHttpError(2, @"соединение закрыто до заголовков");
            return nil;
        }

        [head appendBytes:buffer length:(NSUInteger)got];

        NSRange border = [head rangeOfData:separator
                                   options:0
                                     range:NSMakeRange(0, head.length)];
        if (border.location != NSNotFound) {
            NSUInteger bodyStart = border.location + border.length;
            [tail appendData:[head subdataWithRange:
                              NSMakeRange(bodyStart, head.length - bodyStart)]];

            NSData *headOnly = [head subdataWithRange:NSMakeRange(0, border.location)];
            return [[NSString alloc] initWithData:headOnly encoding:NSISOLatin1StringEncoding];
        }

        if (head.length > 128 * 1024) {
            if (error) *error = VKHttpError(2, @"заголовки без конца");
            return nil;
        }
    }
}

/// Тело, длина которого объявлена заранее.
static NSData *VKHttpReadFixed(VKTls *tls, NSMutableData *already,
                               NSUInteger length, unsigned long long limit,
                               VKHttpProgress progress, NSError **error) {
    NSMutableData *body = [already mutableCopy];
    uint8_t buffer[32768];
    NSUInteger reported = 0;

    unsigned long long total = (length == NSUIntegerMax) ? 0 : (unsigned long long)length;
    if (limit == 0) limit = VKHttpMaxBody;

    while (body.length < length) {
        NSInteger got = [tls readBytes:buffer maxLength:sizeof(buffer) error:error];
        if (got == VKTlsReadTimedOut) continue;
        if (got < 0) return nil;
        if (got == 0) break;            // сервер закрыл раньше обещанного — отдаём что есть

        [body appendBytes:buffer length:(NSUInteger)got];

        if ((unsigned long long)body.length > limit) {
            if (error) *error = VKHttpError(2, @"ответ длиннее разумного");
            return nil;
        }

        // Отчёт не на каждое чтение: на быстрой связи это тысячи вызовов
        // в секунду, и перерисовка обошлась бы дороже самой загрузки.
        if (progress != nil && body.length - reported >= 65536) {
            reported = body.length;
            progress((unsigned long long)body.length, total);
        }
    }

    if (progress != nil) progress((unsigned long long)body.length, total);

    return body;
}

/// Тело «кусками»: перед каждым куском идёт его длина шестнадцатеричным
/// числом, нулевая длина означает конец. Так VK отвечает на LongPoll.
static NSData *VKHttpReadChunked(VKTls *tls, NSMutableData *already,
                                 unsigned long long limit, NSError **error) {
    NSMutableData *buffered = [already mutableCopy];
    NSMutableData *body = [NSMutableData data];
    uint8_t buffer[32768];

    NSData *crlf = [@"\r\n" dataUsingEncoding:NSASCIIStringEncoding];

    if (limit == 0) limit = VKHttpMaxBody;

    while (1) {
        NSRange lineEnd = [buffered rangeOfData:crlf options:0
                                          range:NSMakeRange(0, buffered.length)];

        while (lineEnd.location == NSNotFound) {
            NSInteger got = [tls readBytes:buffer maxLength:sizeof(buffer) error:error];
            if (got == VKTlsReadTimedOut) continue;
            if (got < 0) return nil;
            if (got == 0) return body;      // оборвалось — отдаём собранное

            [buffered appendBytes:buffer length:(NSUInteger)got];
            lineEnd = [buffered rangeOfData:crlf options:0
                                      range:NSMakeRange(0, buffered.length)];
        }

        NSString *sizeLine = [[NSString alloc]
            initWithData:[buffered subdataWithRange:NSMakeRange(0, lineEnd.location)]
                encoding:NSASCIIStringEncoding];

        // После длины через точку с запятой могут идти «расширения» —
        // их никто не использует, но отрезать надо.
        NSRange semicolon = [sizeLine rangeOfString:@";"];
        if (semicolon.location != NSNotFound) {
            sizeLine = [sizeLine substringToIndex:semicolon.location];
        }

        unsigned int chunkSize = 0;
        if (sizeLine.length == 0 ||
            ![[NSScanner scannerWithString:sizeLine] scanHexInt:&chunkSize]) {
            if (error) *error = VKHttpError(2, @"нечитаемая длина куска");
            return nil;
        }

        [buffered replaceBytesInRange:NSMakeRange(0, lineEnd.location + lineEnd.length)
                            withBytes:NULL length:0];

        if (chunkSize == 0) return body;    // последний кусок

        NSUInteger need = (NSUInteger)chunkSize + 2;   // сам кусок плюс завершающий CRLF
        while (buffered.length < need) {
            NSInteger got = [tls readBytes:buffer maxLength:sizeof(buffer) error:error];
            if (got == VKTlsReadTimedOut) continue;
            if (got < 0) return nil;
            if (got == 0) return body;

            [buffered appendBytes:buffer length:(NSUInteger)got];
        }

        [body appendData:[buffered subdataWithRange:NSMakeRange(0, chunkSize)]];
        [buffered replaceBytesInRange:NSMakeRange(0, need) withBytes:NULL length:0];

        if ((unsigned long long)body.length > limit) {
            if (error) *error = VKHttpError(2, @"ответ длиннее разумного");
            return nil;
        }
    }
}

/**
 * Тело ответа — кусками, мимо памяти.
 *
 * Тот же разбор, что в VKHttpReadFixed и VKHttpReadChunked, но без
 * накопления: каждый прочитанный кусок сразу уходит получателю. Два
 * способа передачи тела (длина заранее и «кусками») разобраны здесь
 * вместе, потому что различаются они только тем, откуда берётся конец.
 */
/**
 * Перекачать тело ответа в приёмник.
 *
 * `drained` — дочитано ли тело ровно до конца. Это не то же самое, что
 * «всё прошло хорошо»: приёмник вправе оборвать чтение на середине
 * (так поступает ответ на HEAD), и тогда в трубе остаётся хвост,
 * а соединение годится только на выброс. Дочитанное же до конца
 * соединение можно вернуть в пул — и на видео это главное, что
 * есть: проигрыватель читает запись десятками кусков вразбивку,
 * и каждый кусок стоил рукопожатия TLS.
 */
static BOOL VKHttpPump(VKTls *tls, NSMutableData *tail, NSDictionary *headers,
                       VKHttpSink sink, BOOL *drained, NSError **error) {
    uint8_t buffer[32768];

    if (drained != NULL) *drained = NO;

    NSString *encoding = [[headers objectForKey:@"transfer-encoding"] lowercaseString];
    NSString *contentLength = [headers objectForKey:@"content-length"];

    BOOL chunked = (encoding != nil
                    && [encoding rangeOfString:@"chunked"].location != NSNotFound);

    if (chunked) {
        // Куски разбираются тем же способом, что и при обычном чтении,
        // но собранное тут же отдаётся и забывается.
        NSMutableData *buffered = [tail mutableCopy];
        NSData *crlf = [@"\r\n" dataUsingEncoding:NSASCIIStringEncoding];

        while (1) {
            NSRange lineEnd = [buffered rangeOfData:crlf options:0
                                              range:NSMakeRange(0, buffered.length)];

            while (lineEnd.location == NSNotFound) {
                NSInteger got = [tls readBytes:buffer maxLength:sizeof(buffer) error:error];
                if (got == VKTlsReadTimedOut) continue;
                if (got < 0) return NO;
                if (got == 0) return YES;

                [buffered appendBytes:buffer length:(NSUInteger)got];
                lineEnd = [buffered rangeOfData:crlf options:0
                                          range:NSMakeRange(0, buffered.length)];
            }

            NSString *sizeLine = [[NSString alloc]
                initWithData:[buffered subdataWithRange:NSMakeRange(0, lineEnd.location)]
                    encoding:NSASCIIStringEncoding];

            NSRange semicolon = [sizeLine rangeOfString:@";"];
            if (semicolon.location != NSNotFound) {
                sizeLine = [sizeLine substringToIndex:semicolon.location];
            }

            unsigned int chunkSize = 0;
            if (sizeLine.length == 0 ||
                ![[NSScanner scannerWithString:sizeLine] scanHexInt:&chunkSize]) {
                if (error) *error = VKHttpError(2, @"нечитаемая длина куска");
                return NO;
            }

            [buffered replaceBytesInRange:NSMakeRange(0, lineEnd.location + lineEnd.length)
                                withBytes:NULL length:0];

            if (chunkSize == 0) {
                if (drained != NULL) *drained = YES;
                return YES;
            }

            NSUInteger need = (NSUInteger)chunkSize + 2;
            while (buffered.length < need) {
                NSInteger got = [tls readBytes:buffer maxLength:sizeof(buffer) error:error];
                if (got == VKTlsReadTimedOut) continue;
                if (got < 0) return NO;
                if (got == 0) return YES;

                [buffered appendBytes:buffer length:(NSUInteger)got];
            }

            if (!sink([buffered subdataWithRange:NSMakeRange(0, chunkSize)])) return NO;
            [buffered replaceBytesInRange:NSMakeRange(0, need) withBytes:NULL length:0];
        }
    }

    unsigned long long left = (contentLength != nil)
        ? (unsigned long long)[contentLength longLongValue] : ULLONG_MAX;

    // Лишнее, прочитанное вместе с заголовками: оно уже наше, но принадлежать
    // может и следующему ответу. Тогда соединение переиспользовать нельзя —
    // в нём не хватает байтов, которые мы выбросили.
    BOOL overread = NO;

    if (tail.length > 0) {
        NSUInteger size = (NSUInteger)MIN((unsigned long long)tail.length, left);
        if (!sink([tail subdataWithRange:NSMakeRange(0, size)])) return NO;

        if ((unsigned long long)tail.length > left) overread = YES;
        left -= size;
    }

    while (left > 0) {
        // Читаем не больше, чем осталось от тела: иначе прихватили бы начало
        // следующего ответа и выбросили бы его, а соединение после этого
        // годилось бы только на выброс.
        NSUInteger want = (NSUInteger)MIN((unsigned long long)sizeof(buffer), left);

        NSInteger got = [tls readBytes:buffer maxLength:want error:error];
        if (got == VKTlsReadTimedOut) continue;
        if (got < 0) return NO;
        if (got == 0) break;          // сервер закрыл — для «до закрытия» это конец

        if (!sink([NSData dataWithBytes:buffer length:(NSUInteger)got])) return NO;

        if (left != ULLONG_MAX) left -= (unsigned long long)got;
    }

    // Длину знали и выбрали всю — труба чиста. Если длины не было вовсе
    // (ULLONG_MAX), конец виден только по закрытию, и возвращать нечего.
    if (drained != NULL && left == 0 && !overread) *drained = YES;

    return YES;
}

#pragma mark - Запрос

@implementation VKHttp

+ (NSString *)userAgent {
    // Собирается по устройству: клиент андроидный (иначе ни вход по QR,
    // ни музыка не работают), а модель и экран — настоящие. Подробности
    // и причины — в VKDevice.h.
    return [VKDevice userAgent];
}

+ (NSString *)escape:(NSString *)text {
    if (text.length == 0) return @"";

    // CFURLCreateStringByAddingPercentEscapes, а не stringByAddingPercentEncoding…:
    // второй появился в iOS 7, а нижняя граница здесь 5.0.
    CFStringRef escaped = CFURLCreateStringByAddingPercentEscapes(
        NULL, (__bridge CFStringRef)text, NULL,
        CFSTR("!*'();:@&=+$,/?%#[]"), kCFStringEncodingUTF8);

    return escaped != NULL ? (__bridge_transfer NSString *)escaped : @"";
}

/**
 * Один заход: взять соединение (из пула или новое), отправить, прочитать.
 *
 * `reused` говорит вызывающему, было ли соединение из пула. Это важно для
 * повтора: соединение из пула могло быть закрыто сервером, пока лежало без
 * дела, и обрыв на первом же чтении — не ошибка сети, а обычное дело. Новое
 * же соединение, оборвавшееся сразу, — настоящий отказ, и повторять его
 * незачем.
 */
+ (NSData *)attemptRequest:(NSURLRequest *)request
                 redirects:(NSUInteger)redirects
                  response:(NSHTTPURLResponse **)response
                    reused:(BOOL *)reused
                     limit:(unsigned long long)limit
                  progress:(VKHttpProgress)progress
                 onHeaders:(void (^)(NSHTTPURLResponse *response))onHeaders
                      sink:(VKHttpSink)sink
                     error:(NSError **)error {
    if (redirects > VKHttpMaxRedirects) {
        if (error) *error = VKHttpError(3, @"слишком много переадресаций");
        return nil;
    }

    NSURL *url = request.URL;
    if (url.host.length == 0) {
        if (error) *error = VKHttpError(1, @"нечитаемый адрес");
        return nil;
    }

    if (![[url.scheme lowercaseString] isEqualToString:@"https"]) {
        // Незашифрованных запросов приложение не делает вовсе: единственное,
        // ради чего писался свой транспорт, — контроль над TLS, и дыра
        // в виде http:// обесценила бы всё остальное.
        if (error) *error = VKHttpError(1, @"поддерживается только https");
        return nil;
    }

    uint16_t port = url.port != nil ? (uint16_t)url.port.intValue : 443;

    NSString *path = url.path.length > 0 ? url.path : @"/";
    if (url.query.length > 0) path = [path stringByAppendingFormat:@"?%@", url.query];

    NSString *poolKey = [NSString stringWithFormat:@"%@:%u", url.host, (unsigned)port];

    VKTls *tls = VKHttpTakeConnection(poolKey);
    if (reused != NULL) *reused = (tls != nil);

    if (tls == nil) {
        tls = [[VKTls alloc] initWithHost:url.host port:port];
        tls.insecure = [VKSettings insecureTlsAllowed];

        // Подключаемся не дольше, чем отведено самому запросу. Иначе
        // один недоступный узел держал бы место в очереди картинок все
        // тридцать секунд — а мест там всего три, и два таких узла
        // останавливают загрузку целиком.
        NSTimeInterval limit = request.timeoutInterval > 0
            ? MIN(request.timeoutInterval, VKHttpTimeout)
            : VKHttpTimeout;

        if (![tls connectWithTimeout:limit error:error]) return nil;
    }

    // Тайм-аут чтения берётся из самого запроса: LongPoll ждёт ответа
    // до двадцати пяти секунд, и общий тридцатисекундный ему мал.
    if (request.timeoutInterval > 0) [tls setReadTimeout:request.timeoutInterval];

    // --- запрос ---

    NSString *method = request.HTTPMethod.length > 0 ? request.HTTPMethod : @"GET";
    NSData *body = request.HTTPBody;

    NSMutableString *head = [NSMutableString stringWithFormat:@"%@ %@ HTTP/1.1\r\n", method, path];
    [head appendFormat:@"Host: %@\r\n", url.host];

    NSDictionary *headers = request.allHTTPHeaderFields;
    BOOL hasUserAgent = NO;

    for (NSString *key in headers) {
        if ([[key lowercaseString] isEqualToString:@"host"]) continue;
        if ([[key lowercaseString] isEqualToString:@"user-agent"]) hasUserAgent = YES;
        [head appendFormat:@"%@: %@\r\n", key, [headers objectForKey:key]];
    }

    if (!hasUserAgent) [head appendFormat:@"User-Agent: %@\r\n", [self userAgent]];

    // Сжатие не просим: распаковывать его пришлось бы самим.
    [head appendString:@"Accept-Encoding: identity\r\n"];
    [head appendString:@"Connection: keep-alive\r\n"];

    if (body.length > 0) {
        [head appendFormat:@"Content-Length: %lu\r\n", (unsigned long)body.length];
    }
    [head appendString:@"\r\n"];

    NSData *headData = [head dataUsingEncoding:NSUTF8StringEncoding];
    if ([tls writeBytes:headData.bytes length:headData.length error:error] < 0) {
        [tls close];
        return nil;
    }
    if (body.length > 0 && [tls writeBytes:body.bytes length:body.length error:error] < 0) {
        [tls close];
        return nil;
    }

    // --- ответ ---

    NSMutableData *tail = [NSMutableData data];
    NSString *rawHead = VKHttpReadHead(tls, tail, error);
    if (rawHead == nil) {
        [tls close];
        return nil;
    }

    NSArray *lines = [rawHead componentsSeparatedByString:@"\r\n"];
    if (lines.count == 0) {
        [tls close];
        if (error) *error = VKHttpError(2, @"пустой ответ");
        return nil;
    }

    NSArray *statusParts = [[lines objectAtIndex:0] componentsSeparatedByString:@" "];
    if (statusParts.count < 2) {
        [tls close];
        if (error) *error = VKHttpError(2, @"нечитаемая строка состояния");
        return nil;
    }

    NSInteger status = [[statusParts objectAtIndex:1] integerValue];

    NSMutableDictionary *responseHeaders = [NSMutableDictionary dictionary];
    for (NSUInteger i = 1; i < lines.count; i++) {
        NSString *line = [lines objectAtIndex:i];
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;

        NSString *name = [[line substringToIndex:colon.location] lowercaseString];
        NSString *value = [[line substringFromIndex:colon.location + 1]
                           stringByTrimmingCharactersInSet:
                           [NSCharacterSet whitespaceCharacterSet]];
        [responseHeaders setObject:value forKey:name];
    }

    // --- переадресация ---

    NSString *location = [responseHeaders objectForKey:@"location"];

    if ((status == 301 || status == 302 || status == 303 || status == 307 || status == 308)
        && location != nil) {
        NSURL *next = [NSURL URLWithString:location relativeToURL:url];

        [tls close];

        if (next == nil) {
            if (error) *error = VKHttpError(1, @"нечитаемый адрес переадресации");
            return nil;
        }

        NSMutableURLRequest *followed = [request mutableCopy];
        followed.URL = next;

        // 302 и 303 на практике означают «дальше GET», даже если пришли
        // в ответ на POST: так делают все браузеры, и серверы на это
        // рассчитывают.
        if (status == 303 || status == 302) {
            followed.HTTPMethod = @"GET";
            followed.HTTPBody = nil;
        }

        return [self attemptRequest:followed
                          redirects:redirects + 1
                           response:response
                             reused:NULL
                              limit:limit
                           progress:progress
                          onHeaders:onHeaders
                               sink:sink
                              error:error];
    }

    // --- тело ---

    if (sink != nil) {
        NSHTTPURLResponse *made = [[NSHTTPURLResponse alloc] initWithURL:url
                                                             statusCode:status
                                                            HTTPVersion:@"HTTP/1.1"
                                                           headerFields:responseHeaders];
        if (response != NULL) *response = made;
        if (onHeaders != nil) onHeaders(made);

        BOOL drained = NO;
        BOOL delivered = VKHttpPump(tls, tail, responseHeaders, sink, &drained, error);

        NSString *closing = [[responseHeaders objectForKey:@"connection"] lowercaseString];
        BOOL serverClosing = closing != nil
            && [closing rangeOfString:@"close"].location != NSNotFound;

        // Дочитанное до конца соединение возвращается в пул — и для видео
        // это решает всё. Проигрыватель читает запись вразбивку, кусками
        // по полсотни килобайт, и каждый такой кусок открывал новое
        // соединение с рукопожатием TLS: в журнале с устройства их
        // набиралось по два десятка на одну запись, по полсекунды каждое.
        if (delivered && drained && !serverClosing) {
            VKHttpReturnConnection(poolKey, tls);
        } else {
            [tls close];
        }

        return delivered ? [NSData data] : nil;
    }

    NSData *data = nil;
    BOOL lengthKnown = YES;
    NSString *encoding = [[responseHeaders objectForKey:@"transfer-encoding"] lowercaseString];
    NSString *contentLength = [responseHeaders objectForKey:@"content-length"];

    // Проверка на nil здесь обязательна, и это не перестраховка: сообщение
    // к nil возвращает нулевой NSRange, у которого location == 0, а ноль —
    // это не NSNotFound. Без явной проверки ответ без Transfer-Encoding
    // читался бы как «кусками», и первые же байты картинки принимались бы
    // за длину куска.
    if (encoding != nil && [encoding rangeOfString:@"chunked"].location != NSNotFound) {
        data = VKHttpReadChunked(tls, tail, limit, error);
    } else if (contentLength != nil) {
        data = VKHttpReadFixed(tls, tail, (NSUInteger)[contentLength longLongValue],
                               limit, progress, error);
    } else {
        // Ни длины, ни кусков: конец тела виден только по закрытию
        // соединения, поэтому и оставить его себе нельзя.
        lengthKnown = NO;
        data = VKHttpReadFixed(tls, tail, NSUIntegerMax, limit, progress, error);
    }

    if (data == nil) {
        [tls close];
        return nil;
    }

    // Соединение возвращается в пул, только если ответ дочитан ровно до конца
    // и сервер не попрощался. Та же ловушка с nil: без проверки заголовок,
    // которого нет, читался бы как «сервер закрывает», и в пул не
    // возвращалось бы ни одно соединение.
    NSString *connectionHeader = [[responseHeaders objectForKey:@"connection"] lowercaseString];
    BOOL serverClosing = connectionHeader != nil
        && [connectionHeader rangeOfString:@"close"].location != NSNotFound;

    if (lengthKnown && !serverClosing) {
        VKHttpReturnConnection(poolKey, tls);
    } else {
        [tls close];
    }

    if (response != NULL) {
        *response = [[NSHTTPURLResponse alloc] initWithURL:url
                                                statusCode:status
                                               HTTPVersion:@"HTTP/1.1"
                                              headerFields:responseHeaders];
    }

    return data;
}

+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request
                          response:(NSHTTPURLResponse **)response
                             error:(NSError **)error {
    return [self sendSynchronousRequest:request response:response
                                  limit:0 progress:nil error:error];
}

+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request
                          response:(NSHTTPURLResponse **)response
                             limit:(unsigned long long)limit
                          progress:(VKHttpProgress)progress
                             error:(NSError **)error {
    BOOL reused = NO;
    NSError *attemptError = nil;

    NSData *data = [self attemptRequest:request
                              redirects:0
                               response:response
                                 reused:&reused
                                  limit:limit
                               progress:progress
                              onHeaders:nil
                                   sink:nil
                                  error:&attemptError];

    // Соединение из пула могло быть закрыто сервером, пока лежало без дела.
    // Узнаём мы об этом только на обрыве — тогда пробуем ещё раз, уже
    // с новым: для вызывающего это должно выглядеть как один запрос.
    if (data == nil && reused) {
        attemptError = nil;
        data = [self attemptRequest:request
                          redirects:0
                           response:response
                             reused:NULL
                              limit:limit
                           progress:progress
                          onHeaders:nil
                               sink:nil
                              error:&attemptError];
    }

    if (data == nil && error != NULL) *error = attemptError;
    return data;
}

+ (BOOL)streamRequest:(NSURLRequest *)request
            onHeaders:(void (^)(NSHTTPURLResponse *response))onHeaders
               onData:(VKHttpSink)onData
                error:(NSError **)error {
    return [self streamRequest:request onHeaders:onHeaders onData:onData
                        reused:NULL error:error];
}

+ (BOOL)streamRequest:(NSURLRequest *)request
            onHeaders:(void (^)(NSHTTPURLResponse *response))onHeaders
               onData:(VKHttpSink)onData
               reused:(BOOL *)reused
                error:(NSError **)error {
    if (onData == nil) return NO;

    NSData *outcome = [self attemptRequest:request
                                 redirects:0
                                  response:NULL
                                    reused:reused
                                     limit:0
                                  progress:nil
                                 onHeaders:onHeaders
                                      sink:onData
                                     error:error];

    return outcome != nil;
}

+ (NSData *)dataWithContentsOfURLString:(NSString *)urlString {
    return [self dataWithContentsOfURLString:urlString limit:0 progress:nil];
}

+ (NSData *)dataWithContentsOfURLString:(NSString *)urlString
                                timeout:(NSTimeInterval)timeout {
    return [self dataWithContentsOfURLString:urlString limit:0
                                    progress:nil timeout:timeout];
}

+ (NSData *)dataWithContentsOfURLString:(NSString *)urlString
                                  limit:(unsigned long long)limit
                               progress:(VKHttpProgress)progress {
    return [self dataWithContentsOfURLString:urlString limit:limit
                                    progress:progress timeout:VKHttpTimeout];
}

+ (NSData *)dataWithContentsOfURLString:(NSString *)urlString
                                  limit:(unsigned long long)limit
                               progress:(VKHttpProgress)progress
                                timeout:(NSTimeInterval)timeout {
    NSURL *url = [NSURL URLWithString:urlString];
    if (url == nil) return nil;

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = timeout > 0 ? timeout : VKHttpTimeout;

    NSHTTPURLResponse *response = nil;
    NSError *error = nil;
    NSData *data = [self sendSynchronousRequest:request response:&response
                                          limit:limit progress:progress error:&error];

    if (error != nil) {
        NSLog(@"[VK2U/HTTP] %@ — %@", urlString, error.localizedDescription);
        return nil;
    }
    if (response != nil && (response.statusCode < 200 || response.statusCode >= 300)) {
        NSLog(@"[VK2U/HTTP] %@ — код %ld", urlString, (long)response.statusCode);
        return nil;
    }
    return data;
}

+ (NSData *)postForm:(NSDictionary *)fields
                  to:(NSString *)urlString
             headers:(NSDictionary *)headers
            response:(NSHTTPURLResponse **)response
               error:(NSError **)error {
    NSURL *url = [NSURL URLWithString:urlString];
    if (url == nil) {
        if (error) *error = VKHttpError(1, @"нечитаемый адрес");
        return nil;
    }

    NSMutableString *form = [NSMutableString string];
    for (NSString *name in fields) {
        id value = [fields objectForKey:name];
        if (form.length > 0) [form appendString:@"&"];
        [form appendFormat:@"%@=%@", name, [self escape:[value description]]];
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [form dataUsingEncoding:NSUTF8StringEncoding];
    request.timeoutInterval = VKHttpTimeout;

    [request setValue:@"application/x-www-form-urlencoded;charset=UTF-8"
   forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    for (NSString *name in headers) {
        [request setValue:[headers objectForKey:name] forHTTPHeaderField:name];
    }

    return [self sendSynchronousRequest:request response:response error:error];
}

@end
