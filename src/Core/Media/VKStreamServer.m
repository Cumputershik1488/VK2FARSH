//
//  VKStreamServer.m
//

#import "VKStreamServer.h"
#import "VKHls.h"
#import "VKHttp.h"

#include <sys/socket.h>
#include <sys/types.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

/// Сколько ждём запроса от проигрывателя и сколько — места в его буфере.
/// Проигрыватель может надолго замолчать (пауза, полный буфер), но не
/// навсегда: без предела поток раздачи повис бы до конца работы.
static const struct timeval VKStreamTimeout = { 60, 0 };

@implementation VKStreamServer {
    int _listener;
    uint16_t _port;

    NSLock *_lock;
    NSMutableDictionary *_remotes;      // номер → адрес у ВКонтакте
    NSMutableDictionary *_playlists;    // номер → куски (см. VKHls)
    NSMutableDictionary *_heads;        // номер → заголовки записи
    NSMutableDictionary *_ahead;        // номер → прочитанное впрок
    NSMutableDictionary *_wanted;       // номер плейлиста → желаемое качество

    /**
     * Какой слушатель нынешний.
     *
     * Потоков приёма бывает больше одного: каждый подъём заводит свой.
     * Старому положено тихо уйти, а не поднимать слушателя заново —
     * иначе они принимаются воскрешать друг друга без конца (в журнале
     * это была лавина «accept оборвался — поднимаю заново»).
     */
    NSUInteger _generation;
    NSUInteger _counter;
}

@synthesize port = _port;

+ (VKStreamServer *)shared {
    static VKStreamServer *server = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ server = [[VKStreamServer alloc] init]; });
    return server;
}

- (id)init {
    self = [super init];
    if (self) {
        _listener = -1;
        _lock = [[NSLock alloc] init];
        _remotes = [NSMutableDictionary dictionary];
        _playlists = [NSMutableDictionary dictionary];
        _heads = [NSMutableDictionary dictionary];
        _ahead = [NSMutableDictionary dictionary];
        _wanted = [NSMutableDictionary dictionary];
    }
    return self;
}

#pragma mark - Подъём

/**
 * Слушаем только 127.0.0.1 — и это не осторожность ради галочки.
 *
 * Сервер раздаёт чужую музыку и видео по ссылкам с токеном внутри.
 * Привязка к INADDR_ANY открыла бы это всей сети Wi-Fi, включая чужую
 * в кафе. INADDR_LOOPBACK же недоступен снаружи устройства в принципе.
 */
- (BOOL)start {
    // Замок здесь не лишний: музыку и видео заводят из разных потоков,
    // и без него оба заводили бы по своему слушателю — один из них
    // остался бы висеть навсегда.
    [_lock lock];

    if (_listener >= 0) {
        [_lock unlock];
        return YES;
    }

    BOOL ok = [self listenLocked];
    [_lock unlock];

    return ok;
}

/**
 * Поднять слушателя заново.
 *
 * Нужно после возвращения из фона: система закрывает сокеты у спящего
 * приложения, и наш слушатель просыпается уже недействительным —
 * в журнале это «accept оборвался: Bad file descriptor». Пока он
 * не поднят, ни музыка, ни видео открыться не могут: адрес выдаётся,
 * а подключаться некуда.
 */
- (void)restart {
    [_lock lock];

    int dying = _listener;
    _listener = -1;

    [_lock unlock];

    if (dying >= 0) close(dying);

    [self start];
}

/**
 * Поднять, только если и правда некому слушать.
 *
 * Зовётся при каждом пробуждении приложения, а просыпается оно и после
 * будильника, и после снимка экрана. Закрывать живого слушателя всякий
 * раз незачем: у проигрывателя на руках ссылки с его портом.
 * Жив ли он, спрашиваем у самой системы.
 */
- (void)restartIfNeeded {
    [_lock lock];
    int listener = _listener;
    [_lock unlock];

    if (listener >= 0) {
        struct sockaddr_in address;
        socklen_t size = sizeof(address);

        if (getsockname(listener, (struct sockaddr *)&address, &size) == 0) return;
    }

    [self restart];
}

/// Собственно подъём. Звать с уже взятым замком.
- (BOOL)listenLocked {
    int handle = socket(AF_INET, SOCK_STREAM, 0);
    if (handle < 0) {
        NSLog(@"[VK2U/раздача] сокет не создался: %s", strerror(errno));
        return NO;
    }

    int yes = 1;
    setsockopt(handle, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

    // Без этого запись в закрытое проигрывателем соединение убивает всё
    // приложение сигналом SIGPIPE — а закрывает он его постоянно, просто
    // перемотав запись.
    setsockopt(handle, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));

    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    /**
     * Порт держим прежний, если он уже был.
     *
     * Адреса, которые мы раздали проигрывателю, содержат номер порта:
     * плейлист, куски, кадры. Подняться после сна на новом порту —
     * значит оставить проигрыватель с горстью ссылок в никуда, и запись
     * умирает молча, как только понадобится следующий кусок. Ровно это
     * и случалось при возврате из фона.
     */
    address.sin_port = htons(_port);

    if (bind(handle, (struct sockaddr *)&address, sizeof(address)) < 0) {
        // Прежний порт занят кем-то ещё — берём любой свободный:
        // лучше новый адрес, чем никакого.
        NSLog(@"[VK2U/раздача] порт %u занят (%s), беру любой",
              (unsigned)_port, strerror(errno));

        address.sin_port = 0;

        if (bind(handle, (struct sockaddr *)&address, sizeof(address)) < 0) {
            NSLog(@"[VK2U/раздача] bind не вышел: %s", strerror(errno));
            close(handle);
            return NO;
        }
    }

    if (listen(handle, 8) < 0) {
        NSLog(@"[VK2U/раздача] listen не вышел: %s", strerror(errno));
        close(handle);
        return NO;
    }

    socklen_t size = sizeof(address);
    if (getsockname(handle, (struct sockaddr *)&address, &size) == 0) {
        _port = ntohs(address.sin_port);
    }

    _listener = handle;
    _generation++;

    NSLog(@"[VK2U/раздача] слушаю 127.0.0.1:%u", (unsigned)_port);

    [NSThread detachNewThreadSelector:@selector(acceptLoop:)
                             toTarget:self
                           withObject:[NSNumber numberWithUnsignedInteger:_generation]];

    return YES;
}

- (void)acceptLoop:(NSNumber *)generation {
    NSUInteger mine = [generation unsignedIntegerValue];

    while (1) {
        [_lock lock];
        int listener = (mine == _generation) ? _listener : -1;
        [_lock unlock];

        // Слушателя сменили — этот поток больше не нужен и уходит молча.
        if (listener < 0) return;

        struct sockaddr_in from;
        socklen_t size = sizeof(from);

        int client = accept(listener, (struct sockaddr *)&from, &size);

        if (client < 0) {
            // Ни одна из этих бед слушателя не касается: прерванный вызов,
            // оборванное на подлёте соединение, нечего принимать прямо
            // сейчас. Раньше любая из них считалась смертью слушателя,
            // и он поднимался заново — а поднятый поток видел ту же беду
            // и поднимал ещё один. Отсюда и лавина в журнале.
            if (errno == EINTR || errno == ECONNABORTED || errno == EAGAIN) continue;

            NSLog(@"[VK2U/раздача] accept оборвался: %s — поднимаю слушателя заново",
                  strerror(errno));

            [self performSelectorOnMainThread:@selector(restart)
                                   withObject:nil
                                waitUntilDone:NO];
            return;
        }

        int yes = 1;
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &VKStreamTimeout, sizeof(VKStreamTimeout));
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &VKStreamTimeout, sizeof(VKStreamTimeout));

        // Каждое соединение — своя работа: проигрыватель открывает
        // несколько сразу (плейлист и куски вперёд), и последовательная
        // обработка означала бы заикание на каждом куске.
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            @autoreleasepool {
                [self serve:client];
                close(client);
            }
        });
    }
}

#pragma mark - Запись в сокет

/// Записать всё до последнего байта. Возвращает NO, если соединение
/// закрыто с той стороны, — для раздачи это обычное дело, а не беда.
static BOOL VKStreamWrite(int client, const void *bytes, size_t length) {
    const uint8_t *from = (const uint8_t *)bytes;
    size_t left = length;

    while (left > 0) {
        ssize_t sent = send(client, from, left, 0);

        if (sent > 0) {
            from += sent;
            left -= (size_t)sent;
            continue;
        }

        if (sent < 0 && errno == EINTR) continue;
        return NO;
    }

    return YES;
}

static BOOL VKStreamWriteString(int client, NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    return VKStreamWrite(client, data.bytes, data.length);
}

/// Ответ целиком. `bodyWanted` — NO для запроса HEAD: заголовки те же,
/// тела нет. Проигрыватели спрашивают HEAD, прежде чем открыть запись,
/// и лишнее тело в ответ на такой запрос они принимают за начало
/// следующего ответа.
static void VKStreamAnswerBody(int client, NSInteger status, NSString *reason,
                               NSString *type, NSData *body, BOOL bodyWanted) {
    NSMutableString *head = [NSMutableString stringWithFormat:
                             @"HTTP/1.1 %ld %@\r\n", (long)status, reason];
    [head appendFormat:@"Content-Type: %@\r\n", type];
    [head appendFormat:@"Content-Length: %lu\r\n", (unsigned long)body.length];
    [head appendString:@"Accept-Ranges: bytes\r\n"];
    [head appendString:@"Connection: close\r\n\r\n"];

    if (!VKStreamWriteString(client, head)) return;
    if (bodyWanted && body.length > 0) VKStreamWrite(client, body.bytes, body.length);
}

/// Ответ на запрос, тело которого нужно целиком.
static void VKStreamAnswer(int client, NSInteger status, NSString *reason,
                           NSString *type, NSData *body) {
    VKStreamAnswerBody(client, status, reason, type, body, YES);
}

#pragma mark - Разбор запроса

/// Заголовки запроса целиком. Читаем до пустой строки, но не больше
/// восьми килобайт: запрос от проигрывателя короче в десять раз,
/// а всё, что длиннее, — не наш запрос.
static NSString *VKStreamReadHead(int client) {
    NSMutableData *head = [NSMutableData data];
    uint8_t buffer[1024];

    NSData *marker = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];

    while (head.length < 8192) {
        NSRange end = [head rangeOfData:marker options:0
                                  range:NSMakeRange(0, head.length)];
        if (end.location != NSNotFound) break;

        ssize_t got = recv(client, buffer, sizeof(buffer), 0);
        if (got <= 0) return nil;

        [head appendBytes:buffer length:(NSUInteger)got];
    }

    return [[NSString alloc] initWithData:head encoding:NSISOLatin1StringEncoding];
}

- (void)serve:(int)client {
    NSString *head = VKStreamReadHead(client);
    if (head.length == 0) return;

    NSArray *lines = [head componentsSeparatedByString:@"\r\n"];
    NSArray *parts = [[lines objectAtIndex:0] componentsSeparatedByString:@" "];

    if (parts.count < 2) {
        VKStreamAnswer(client, 400, @"Bad Request", @"text/plain",
                       [@"нечитаемый запрос" dataUsingEncoding:NSUTF8StringEncoding]);
        return;
    }

    NSString *method = [[parts objectAtIndex:0] uppercaseString];
    BOOL bodyWanted = ![method isEqualToString:@"HEAD"];

    NSString *path = [parts objectAtIndex:1];

    // Хвост с вопросительным знаком проигрыватель дописывает сам, когда
    // запоминает положение в записи; для нас он ничего не значит.
    NSRange query = [path rangeOfString:@"?"];
    if (query.location != NSNotFound) path = [path substringToIndex:query.location];

    // Из всех заголовков нам нужен один: Range. Его проигрыватель шлёт,
    // когда перематывает, и переносить его к серверу обязательно —
    // иначе перемотка означала бы перекачивание файла с начала.
    NSString *range = nil;

    for (NSUInteger i = 1; i < lines.count; i++) {
        NSString *line = [lines objectAtIndex:i];
        if (line.length == 0) break;

        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;

        NSString *name = [[line substringToIndex:colon.location] lowercaseString];
        if (![name isEqualToString:@"range"]) continue;

        range = [[line substringFromIndex:colon.location + 1]
                 stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    }

    if ([path hasPrefix:@"/v/"]) {
        // Расширение в адресе для нас лишнее: номер лежит перед ним.
        NSString *key = [[path substringFromIndex:3] stringByDeletingPathExtension];

        [self serveVideo:key range:range to:client body:bodyWanted];
        return;
    }

    if ([path hasPrefix:@"/m/"]) {
        NSString *key = [[path substringFromIndex:3] stringByDeletingPathExtension];

        [self serveVideoPlaylist:key to:client body:bodyWanted];
        return;
    }

    if ([path hasPrefix:@"/a/"]) {
        [self serveAudio:[path substringFromIndex:3] to:client body:bodyWanted];
        return;
    }

    VKStreamAnswer(client, 404, @"Not Found", @"text/plain",
                   [@"нет такого" dataUsingEncoding:NSUTF8StringEncoding]);
}

#pragma mark - Учёт потоков

- (NSString *)remember:(NSString *)remote {
    [_lock lock];

    _counter++;
    NSString *key = [NSString stringWithFormat:@"%lu", (unsigned long)_counter];
    [_remotes setObject:remote forKey:key];

    [_lock unlock];

    return key;
}

- (NSString *)remoteFor:(NSString *)key {
    [_lock lock];
    NSString *remote = [_remotes objectForKey:key];
    [_lock unlock];

    return remote;
}

- (NSString *)addressForVideo:(NSString *)remote {
    if (remote.length == 0 || ![self start]) return nil;

    // Расширение .mp4 — не украшение, ровно как .m3u8 у музыки.
    // MPMoviePlayerController решает по нему, чего ждать от адреса;
    // без расширения он выясняет это сам — лишними запросами, каждый
    // из которых стоит рукопожатия TLS до CDN. На старом устройстве
    // это несколько секунд до первого кадра, а иногда и отказ.
    return [NSString stringWithFormat:@"http://127.0.0.1:%u/v/%@.mp4",
            (unsigned)_port, [self remember:remote]];
}

- (NSString *)addressForAudio:(NSString *)remote {
    if (remote.length == 0 || ![self start]) return nil;

    // Расширение .m3u8 в адресе — не украшение: AVPlayer смотрит на него,
    // решая, потоковое это вещание или обычный файл, и ошибается,
    // когда расширения нет вовсе.
    return [NSString stringWithFormat:@"http://127.0.0.1:%u/a/%@.m3u8",
            (unsigned)_port, [self remember:remote]];
}

#pragma mark - Видео

#pragma mark - Чтение впрок

/**
 * Сколько читаем вперёд.
 *
 * Проигрыватель ищет в записи оглавление и читает её крошечными кусками
 * по восемь килобайт — в журнале с устройства таких запросов на одну
 * запись набиралось под три десятка, и каждый стоил обращения к CDN
 * с его задержкой. Восемь килобайт по сети просить бессмысленно: столько
 * же времени уйдёт и на полмегабайта.
 *
 * Поэтому на мелкий запрос мы берём у сервера сразу полмегабайта,
 * отдаём проигрывателю спрошенное, а остальное держим при себе.
 * Следующие куски он получает из памяти — без сети вовсе.
 */
static const unsigned long long VKStreamAhead = 512 * 1024;

/// До какого размера запрос считается мелким и его стоит расширять.
static const unsigned long long VKStreamSmall = 64 * 1024;

/// Разбор «Range: bytes=НАЧАЛО-КОНЕЦ». NO — не тот вид, читаем как есть.
static BOOL VKStreamParseRange(NSString *range, unsigned long long *from,
                               unsigned long long *to) {
    if (range.length == 0) return NO;

    NSRange equals = [range rangeOfString:@"="];
    if (equals.location == NSNotFound) return NO;

    NSString *pair = [range substringFromIndex:equals.location + 1];
    NSRange dash = [pair rangeOfString:@"-"];
    if (dash.location == NSNotFound || dash.location == 0) return NO;

    NSString *tail = [pair substringFromIndex:dash.location + 1];
    if (tail.length == 0) return NO;              // «с такого-то и до конца»

    *from = (unsigned long long)[[pair substringToIndex:dash.location] longLongValue];
    *to = (unsigned long long)[tail longLongValue];

    return *to >= *from;
}

/// Длина записи из «Content-Range: bytes 0-1/12345». Ноль — не разобралось.
static unsigned long long VKStreamTotalFrom(NSString *contentRange) {
    NSRange slash = [contentRange rangeOfString:@"/"];
    if (slash.location == NSNotFound) return 0;

    NSString *tail = [contentRange substringFromIndex:slash.location + 1];
    return (unsigned long long)[tail longLongValue];
}

/// Прочитанное впрок, если спрошенное целиком лежит внутри него.
- (NSData *)aheadForKey:(NSString *)key
                   from:(unsigned long long)from
                     to:(unsigned long long)to
                  total:(unsigned long long *)total
                   type:(NSString **)type {
    [_lock lock];

    NSDictionary *block = [_ahead objectForKey:key];
    NSData *found = nil;

    if (block != nil) {
        unsigned long long start = [[block objectForKey:@"from"] unsignedLongLongValue];
        NSData *data = [block objectForKey:@"data"];

        if (from >= start && to < start + (unsigned long long)data.length) {
            NSRange piece = NSMakeRange((NSUInteger)(from - start),
                                        (NSUInteger)(to - from + 1));
            found = [data subdataWithRange:piece];

            if (total != NULL) {
                *total = [[block objectForKey:@"total"] unsignedLongLongValue];
            }
            if (type != NULL) *type = [block objectForKey:@"type"];
        }
    }

    [_lock unlock];
    return found;
}

- (void)rememberAhead:(NSData *)data
                   at:(unsigned long long)from
                total:(unsigned long long)total
                 type:(NSString *)type
               forKey:(NSString *)key {
    if (data.length == 0 || key.length == 0) return;

    [_lock lock];

    // Держим прочитанное только для той записи, которую смотрят сейчас,
    // и для предыдущей: полмегабайта на каждую — не та плата, чтобы
    // копить их за всю работу приложения.
    if (_ahead.count > 1 && [_ahead objectForKey:key] == nil) {
        [_ahead removeAllObjects];
    }

    NSDictionary *block = [NSDictionary dictionaryWithObjectsAndKeys:
                           [NSNumber numberWithUnsignedLongLong:from], @"from",
                           [NSNumber numberWithUnsignedLongLong:total], @"total",
                           (type.length > 0 ? type : @"video/mp4"), @"type",
                           data, @"data",
                           nil];

    [_ahead setObject:block forKey:key];
    [_lock unlock];
}

/// Ответ куском записи: заголовки по правилам 206 и тело следом.
static void VKStreamAnswerPiece(int client, NSData *piece, unsigned long long from,
                                unsigned long long total, NSString *type) {
    NSMutableString *head = [NSMutableString stringWithString:@"HTTP/1.1 206 Partial Content\r\n"];

    [head appendFormat:@"Content-Type: %@\r\n", type.length > 0 ? type : @"video/mp4"];
    [head appendFormat:@"Content-Length: %lu\r\n", (unsigned long)piece.length];
    [head appendFormat:@"Content-Range: bytes %llu-%llu/%llu\r\n",
                       from, from + (unsigned long long)piece.length - 1, total];
    [head appendString:@"Accept-Ranges: bytes\r\n"];
    [head appendString:@"Connection: close\r\n\r\n"];

    if (!VKStreamWriteString(client, head)) return;
    VKStreamWrite(client, piece.bytes, piece.length);
}

/// Заголовки записи, уже спрошенные однажды: тип и длина.
- (NSDictionary *)headFor:(NSString *)key {
    [_lock lock];
    NSDictionary *known = [_heads objectForKey:key];
    [_lock unlock];

    return known;
}

- (void)rememberHead:(NSDictionary *)head forKey:(NSString *)key {
    if (head.count == 0 || key.length == 0) return;

    [_lock lock];
    [_heads setObject:head forKey:key];
    [_lock unlock];
}

/**
 * Мелкий кусок — из памяти или с запасом вперёд.
 *
 * NO означает «не мой случай»: запрос крупный, открытый или что-то
 * не сошлось, — и дальше он идёт обычным путём, потоком.
 */
- (BOOL)serveAhead:(NSString *)key
            remote:(NSString *)remote
             range:(NSString *)range
                to:(int)client {
    unsigned long long from = 0;
    unsigned long long to = 0;

    if (!VKStreamParseRange(range, &from, &to)) return NO;

    unsigned long long length = to - from + 1;
    if (length > VKStreamSmall) return NO;

    // Уже лежит у нас — отдаём не сходя с места.
    unsigned long long total = 0;
    NSString *type = nil;
    NSData *piece = [self aheadForKey:key from:from to:to total:&total type:&type];

    if (piece != nil && total > 0) {
        VKStreamAnswerPiece(client, piece, from, total, type);

        NSLog(@"[VK2U/раздача] GET bytes=%llu-%llu: из памяти, отдано %lu",
              from, to, (unsigned long)piece.length);
        return YES;
    }

    NSURL *url = [NSURL URLWithString:remote];
    if (url == nil) return NO;

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    [request setValue:[NSString stringWithFormat:@"bytes=%llu-%llu",
                       from, from + VKStreamAhead - 1]
   forHTTPHeaderField:@"Range"];

    NSMutableData *body = [NSMutableData data];
    __block BOOL partial = NO;
    __block unsigned long long known = 0;
    __block NSString *kind = nil;

    NSDate *started = [NSDate date];
    BOOL reused = NO;
    NSError *error = nil;

    BOOL ok = [VKHttp streamRequest:request onHeaders:^(NSHTTPURLResponse *answer) {
        NSDictionary *headers = [answer allHeaderFields];

        partial = (answer.statusCode == 206);
        kind = [headers objectForKey:@"content-type"];
        known = VKStreamTotalFrom([headers objectForKey:@"content-range"]);
    } onData:^BOOL(NSData *chunk) {
        [body appendData:chunk];
        return YES;
    } reused:&reused error:&error];

    // Не 206, не разобрали длину, прислали меньше спрошенного — значит
    // сервер понял запрос по-своему. Пусть кусок идёт обычным путём.
    if (!ok || !partial || known == 0 || (unsigned long long)body.length < length) return NO;

    [self rememberAhead:body at:from total:known type:kind forKey:key];

    piece = [body subdataWithRange:NSMakeRange(0, (NSUInteger)length)];
    VKStreamAnswerPiece(client, piece, from, known, kind);

    NSLog(@"[VK2U/раздача] GET bytes=%llu-%llu: впрок %lu за %.1f с%@",
          from, to, (unsigned long)body.length, -[started timeIntervalSinceNow],
          (reused ? @", соединение прежнее" : @""));

    return YES;
}

/**
 * Видео переносится к ВКонтакте как есть: тот же путь, тот же Range,
 * тот же ответ обратно. Ничего не разбирается и не копится в памяти.
 *
 * Кроме одного: заголовки записи запоминаются. Проигрыватель спрашивает
 * их отдельным HEAD, и не по разу — а каждый такой вопрос, уйдя к CDN,
 * стоит полного рукопожатия TLS: на iPad 2 это до секунды, и все они
 * складываются в «запись думает».
 */
- (void)serveVideo:(NSString *)key range:(NSString *)range to:(int)client body:(BOOL)bodyWanted {
    NSString *remote = [self remoteFor:key];

    if (remote == nil) {
        VKStreamAnswer(client, 404, @"Not Found", @"text/plain", nil);
        return;
    }

    // Тот же вопрос, что уже задавали: отвечаем из памяти, никуда не ходя.
    if (!bodyWanted && range.length == 0) {
        NSDictionary *known = [self headFor:key];

        if (known != nil) {
            NSMutableString *head = [NSMutableString stringWithString:@"HTTP/1.1 200 OK\r\n"];

            for (NSString *name in known) {
                [head appendFormat:@"%@: %@\r\n", name, [known objectForKey:name]];
            }

            [head appendString:@"Accept-Ranges: bytes\r\n"];
            [head appendString:@"Connection: close\r\n\r\n"];

            VKStreamWriteString(client, head);
            return;
        }
    }

    // Мелкие куски берём с запасом и отдаём из памяти: проигрыватель
    // просит их десятками подряд, и ходить за каждым к CDN — это вся
    // задержка старта длинной записи.
    if (bodyWanted && [self serveAhead:key remote:remote range:range to:client]) return;

    NSURL *url = [NSURL URLWithString:remote];
    if (url == nil) {
        VKStreamAnswer(client, 502, @"Bad Gateway", @"text/plain", nil);
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    if (range.length > 0) [request setValue:range forHTTPHeaderField:@"Range"];

    __block BOOL headSent = NO;
    __block unsigned long long sent = 0;
    BOOL reused = NO;

    NSDate *started = [NSDate date];
    __block NSTimeInterval untilHead = 0;

    NSError *error = nil;
    BOOL ok = [VKHttp streamRequest:request onHeaders:^(NSHTTPURLResponse *answer) {
        untilHead = -[started timeIntervalSinceNow];

        NSDictionary *headers = [answer allHeaderFields];

        NSMutableString *head = [NSMutableString stringWithFormat:
            @"HTTP/1.1 %ld %@\r\n", (long)answer.statusCode,
            (answer.statusCode == 206 ? @"Partial Content" : @"OK")];

        NSArray *pass = [NSArray arrayWithObjects:@"content-type", @"content-length",
                                                  @"content-range", @"accept-ranges", nil];

        NSMutableDictionary *kept = [NSMutableDictionary dictionary];

        for (NSString *name in pass) {
            NSString *value = [headers objectForKey:name];
            if (value.length == 0) continue;

            [head appendFormat:@"%@: %@\r\n", name, value];

            // Запоминаем только то, что не зависит от куска: длина и тип
            // у всей записи одни, а content-range — у каждого свой.
            if ([name isEqualToString:@"content-type"] ||
                ([name isEqualToString:@"content-length"] && range.length == 0)) {
                [kept setObject:value forKey:name];
            }
        }

        if (range.length == 0) [self rememberHead:kept forKey:key];

        // Перемотка живёт этим заголовком: без него проигрыватель считает,
        // что запись можно только слушать с начала, и прячет ползунок.
        if ([headers objectForKey:@"accept-ranges"] == nil) {
            [head appendString:@"Accept-Ranges: bytes\r\n"];
        }

        [head appendString:@"Connection: close\r\n\r\n"];

        headSent = VKStreamWriteString(client, head);
    } onData:^BOOL(NSData *chunk) {
        if (!headSent) return NO;

        // На HEAD заголовки уже ушли, а тело не нужно: возврат NO
        // прекращает чтение, и соединение с ВКонтакте закрывается.
        if (!bodyWanted) return NO;

        sent += chunk.length;
        return VKStreamWrite(client, chunk.bytes, chunk.length);
    } reused:&reused error:&error];

    if (!ok && !headSent && bodyWanted) {
        NSLog(@"[VK2U/раздача] видео не пошло: %@", error.localizedDescription);
        VKStreamAnswer(client, 502, @"Bad Gateway", @"text/plain", nil);
        return;
    }

    // По этой строке и видно, где уходит время: рукопожатие с CDN
    // и первый ответ — в «заголовках», всё остальное — сама раздача.
    // «Соединение прежнее» значит, что рукопожатия TLS не было вовсе:
    // проигрыватель читает запись десятками кусков вразбивку, и раньше
    // каждый кусок стоил отдельного рукопожатия по полсекунды.
    NSLog(@"[VK2U/раздача] %@ %@: заголовки %.1f с, отдано %llu за %.1f с%@",
          (bodyWanted ? @"GET" : @"HEAD"),
          (range.length > 0 ? range : @"целиком"),
          untilHead, sent, -[started timeIntervalSinceNow],
          (reused ? @", соединение прежнее" : @""));
}

#pragma mark - Плейлист видео

- (NSString *)addressForPlaylist:(NSString *)remote quality:(NSInteger)quality {
    if (remote.length == 0 || ![self start]) return nil;

    NSString *key = [self remember:remote];

    [_lock lock];
    [_wanted setObject:[NSNumber numberWithInteger:quality] forKey:key];
    [_lock unlock];

    // Расширение .m3u8 обязательно: и AVPlayer, и системный проигрыватель
    // решают по нему, что перед ними список кусков, а не файл.
    return [NSString stringWithFormat:@"http://127.0.0.1:%u/m/%@.m3u8",
            (unsigned)_port, key];
}

/// Какое качество просили для этого плейлиста.
- (NSInteger)wantedForKey:(NSString *)key {
    [_lock lock];
    NSNumber *value = [_wanted objectForKey:key];
    [_lock unlock];

    return value != nil ? [value integerValue] : 0;
}

/**
 * Выбрать из общего плейлиста один поток.
 *
 * В общем плейлисте строки идут парами: `#EXT-X-STREAM-INF:…RESOLUTION=1280x720`
 * и следом адрес. Берём тот, чья высота ближе всего снизу к спрошенной, —
 * то же правило, что и у файлов (см. VKVideo.h). Не нашлось ни одного
 * с разрешением — берём первый попавшийся.
 */
static NSString *VKStreamPickVariant(NSString *playlist, NSInteger quality) {
    NSArray *lines = [playlist componentsSeparatedByString:@"\n"];

    NSString *best = nil;
    NSInteger bestHeight = 0;

    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *line = [[lines objectAtIndex:i]
                          stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];

        if (![line hasPrefix:@"#EXT-X-STREAM-INF"]) continue;

        NSString *address = nil;

        for (NSUInteger k = i + 1; k < lines.count; k++) {
            NSString *next = [[lines objectAtIndex:k]
                              stringByTrimmingCharactersInSet:
                              [NSCharacterSet whitespaceAndNewlineCharacterSet]];

            if (next.length == 0 || [next hasPrefix:@"#"]) continue;

            address = next;
            break;
        }

        if (address.length == 0) continue;

        NSInteger height = 0;
        NSRange mark = [line rangeOfString:@"RESOLUTION="];

        if (mark.location != NSNotFound) {
            NSString *tail = [line substringFromIndex:mark.location + mark.length];
            NSRange cross = [tail rangeOfString:@"x"];

            if (cross.location != NSNotFound) {
                height = [[tail substringFromIndex:cross.location + 1] integerValue];
            }
        }

        // Первый годится всегда: иначе при незнакомой разметке мы остались
        // бы вовсе без потока.
        if (best == nil) {
            best = address;
            bestHeight = height;
            continue;
        }

        if (quality <= 0) continue;

        BOOL better = (height <= quality && height > bestHeight)
                   || (bestHeight > quality && height < bestHeight);

        if (better) {
            best = address;
            bestHeight = height;
        }
    }

    return best;
}

/// Адрес из строки плейлиста — он бывает и относительным.
static NSString *VKStreamResolve(NSString *line, NSString *base) {
    NSURL *url = [NSURL URLWithString:line relativeToURL:[NSURL URLWithString:base]];
    return url != nil ? [url absoluteString] : line;
}

/**
 * Плейлист, переписанный на нас.
 *
 * Каждый адрес внутри заменяется нашим: вложенные плейлисты уходят
 * на /m/, куски и ключи — на /v/. Ничего другого в плейлисте не трогаем:
 * длительности, метки времени и прочее проигрыватель разберёт сам.
 */
- (NSString *)rewrite:(NSString *)playlist base:(NSString *)base {
    NSArray *lines = [playlist componentsSeparatedByString:@"\n"];
    NSMutableString *out = [NSMutableString string];

    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *raw = [lines objectAtIndex:i];
        NSString *line = [raw stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];

        if (line.length == 0) {
            [out appendString:@"\n"];
            continue;
        }

        if ([line hasPrefix:@"#"]) {
            // Ключ шифрования — тоже адрес, и до него проигрыватель сам
            // не дойдёт. У видео ВКонтакте его обычно нет, но плейлист
            // с ним не должен ломаться.
            NSRange mark = [line rangeOfString:@"URI=\""];

            if (mark.location != NSNotFound) {
                NSUInteger from = mark.location + mark.length;
                NSRange rest = NSMakeRange(from, line.length - from);
                NSRange end = [line rangeOfString:@"\"" options:0 range:rest];

                if (end.location != NSNotFound) {
                    NSString *inside = [line substringWithRange:
                                        NSMakeRange(from, end.location - from)];

                    NSString *ours = [NSString stringWithFormat:@"http://127.0.0.1:%u/v/%@",
                                      (unsigned)_port,
                                      [self remember:VKStreamResolve(inside, base)]];

                    line = [line stringByReplacingCharactersInRange:
                            NSMakeRange(from, end.location - from) withString:ours];
                }
            }

            [out appendFormat:@"%@\n", line];
            continue;
        }

        NSString *full = VKStreamResolve(line, base);
        BOOL nested = ([full rangeOfString:@".m3u8"].location != NSNotFound);

        [out appendFormat:@"http://127.0.0.1:%u/%@/%@%@\n",
                          (unsigned)_port,
                          (nested ? @"m" : @"v"),
                          [self remember:full],
                          (nested ? @".m3u8" : @".ts")];
    }

    return out;
}

- (void)serveVideoPlaylist:(NSString *)key to:(int)client body:(BOOL)bodyWanted {
    NSString *remote = [self remoteFor:key];

    if (remote == nil) {
        VKStreamAnswer(client, 404, @"Not Found", @"text/plain", nil);
        return;
    }

    NSDate *started = [NSDate date];
    NSData *data = [VKHttp dataWithContentsOfURLString:remote timeout:15.0];

    if (data.length == 0) {
        NSLog(@"[VK2U/раздача] плейлист не пришёл: %@", remote);
        VKStreamAnswer(client, 502, @"Bad Gateway", @"text/plain", nil);
        return;
    }

    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (text == nil) {
        VKStreamAnswer(client, 502, @"Bad Gateway", @"text/plain", nil);
        return;
    }

    NSString *base = remote;

    // Общий плейлист с перечнем качеств: выбираем одно и работаем дальше
    // уже с ним. Так проигрыватель получает готовый список кусков,
    // а не список списков, и не тратит лишний круг.
    if ([text rangeOfString:@"#EXT-X-STREAM-INF"].location != NSNotFound) {
        NSInteger quality = [self wantedForKey:key];
        NSString *variant = VKStreamPickVariant(text, quality);

        if (variant.length > 0) {
            base = VKStreamResolve(variant, remote);

            NSData *inner = [VKHttp dataWithContentsOfURLString:base timeout:15.0];
            NSString *innerText = inner.length > 0
                ? [[NSString alloc] initWithData:inner encoding:NSUTF8StringEncoding]
                : nil;

            if (innerText.length > 0) text = innerText;
        }
    }

    NSString *ours = [self rewrite:text base:base];
    NSData *body = [ours dataUsingEncoding:NSUTF8StringEncoding];

    NSLog(@"[VK2U/раздача] плейлист видео готов за %.1f с, строк %lu",
          -[started timeIntervalSinceNow],
          (unsigned long)[[ours componentsSeparatedByString:@"\n"] count]);

    VKStreamAnswerBody(client, 200, @"OK", @"application/vnd.apple.mpegurl", body, bodyWanted);
}

#pragma mark - Музыка

- (void)serveAudio:(NSString *)tail to:(int)client body:(BOOL)bodyWanted {
    // `<номер>.m3u8` — плейлист, `<номер>/<n>.ts` — кусок.
    NSRange slash = [tail rangeOfString:@"/"];

    if (slash.location == NSNotFound) {
        NSString *key = [tail stringByDeletingPathExtension];
        [self servePlaylist:key to:client body:bodyWanted];
        return;
    }

    NSString *key = [tail substringToIndex:slash.location];
    NSString *rest = [tail substringFromIndex:slash.location + 1];

    [self serveSegment:[[rest stringByDeletingPathExtension] integerValue]
                 ofKey:key
                    to:client
                  body:bodyWanted];
}

- (void)servePlaylist:(NSString *)key to:(int)client body:(BOOL)bodyWanted {
    NSString *remote = [self remoteFor:key];

    if (remote == nil) {
        VKStreamAnswer(client, 404, @"Not Found", @"text/plain", nil);
        return;
    }

    NSString *prefix = [NSString stringWithFormat:@"/a/%@", key];
    NSString *address = remote;
    NSDictionary *prepared = nil;

    // Список качеств может указывать на другой список — но не бесконечно:
    // три захода с запасом покрывают всё, что встречается.
    for (int depth = 0; depth < 3; depth++) {
        NSData *playlist = [VKHttp dataWithContentsOfURLString:address];

        if (playlist.length == 0) {
            NSLog(@"[VK2U/раздача] плейлист не скачался: %@", address);
            VKStreamAnswer(client, 502, @"Bad Gateway", @"text/plain", nil);
            return;
        }

        if (![VKHls looksLikePlaylist:playlist]) {
            // По ссылке оказался обычный файл, а не плейлист. Такое
            // ВКонтакте отдаёт для голосовых сообщений и старых записей.
            // Отправляем проигрыватель на путь для видео — он переносит
            // запрос как есть, вместе с Range.
            // Прямая ссылка на mp3 — самый быстрый случай: ни разбора
            // плейлиста, ни расшифровки кусков.
            NSLog(@"[VK2U/раздача] прямая ссылка на файл, плейлист не нужен");

            NSString *head = [NSString stringWithFormat:
                @"HTTP/1.1 302 Found\r\nLocation: /v/%@\r\n"
                 "Content-Length: 0\r\nConnection: close\r\n\r\n", key];

            VKStreamWriteString(client, head);
            return;
        }

        prepared = [VKHls prepareStreamFromPlaylist:playlist address:address prefix:prefix];

        NSString *variant = [prepared objectForKey:@"variant"];
        if (variant == nil) break;

        address = variant;
        prepared = nil;
    }

    NSArray *segments = [prepared objectForKey:@"segments"];
    NSString *text = [prepared objectForKey:@"playlist"];

    if (segments.count == 0 || text.length == 0) {
        VKStreamAnswer(client, 502, @"Bad Gateway", @"text/plain", nil);
        return;
    }

    [_lock lock];
    [_playlists setObject:segments forKey:key];
    [_lock unlock];

    NSLog(@"[VK2U/раздача] плейлист готов: %lu кусков", (unsigned long)segments.count);

    VKStreamAnswerBody(client, 200, @"OK", @"application/vnd.apple.mpegurl",
                       [text dataUsingEncoding:NSUTF8StringEncoding], bodyWanted);
}

- (void)serveSegment:(NSInteger)index
               ofKey:(NSString *)key
                  to:(int)client
                body:(BOOL)bodyWanted {
    [_lock lock];
    NSArray *segments = [_playlists objectForKey:key];
    [_lock unlock];

    if (index < 0 || index >= (NSInteger)segments.count) {
        VKStreamAnswer(client, 404, @"Not Found", @"text/plain", nil);
        return;
    }

    NSDictionary *segment = [segments objectAtIndex:(NSUInteger)index];

    NSData *data = [VKHttp dataWithContentsOfURLString:[segment objectForKey:@"address"]];

    if (data.length == 0) {
        NSLog(@"[VK2U/раздача] кусок %ld не скачался", (long)index);
        VKStreamAnswer(client, 502, @"Bad Gateway", @"text/plain", nil);
        return;
    }

    NSData *secret = [segment objectForKey:@"key"];

    if (secret != nil) {
        NSData *plain = [VKHls decryptSegment:data
                                          key:secret
                                           iv:[segment objectForKey:@"iv"]];

        if (plain == nil) {
            NSLog(@"[VK2U/раздача] кусок %ld не расшифровался", (long)index);
            VKStreamAnswer(client, 502, @"Bad Gateway", @"text/plain", nil);
            return;
        }

        data = plain;
    }

    VKStreamAnswerBody(client, 200, @"OK", @"video/MP2T", data, bodyWanted);
}

@end
