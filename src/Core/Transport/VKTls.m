//
//  VKTls.m
//

#import "VKTls.h"
#import "VKSettings.h"

#include <sys/socket.h>
#include <sys/time.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>

#include <openssl/ssl.h>
#include <openssl/err.h>
#include <openssl/x509v3.h>

NSString *const VKTlsErrorDomain = @"ru.computershik.vk2u.tls";
const NSInteger VKTlsReadTimedOut = -2;

static SSL_CTX *gContext = NULL;
static int gRootsLoaded = 0;

/**
 * Согласованные сессии TLS — чтобы не согласовывать их заново.
 *
 * Полное рукопожатие — это обмен ключами и проверка цепочки сертификатов,
 * и на iPad 2 оно стоит до секунды. Пока соединение одно, это терпимо.
 * Но видео их открывает несколько сразу: проигрыватель спрашивает
 * заголовки, потом начало записи, потом куски вперёд — и каждое такое
 * соединение платило рукопожатием заново. Отсюда и «запись думает
 * десять секунд, а иногда не открывается вовсе».
 *
 * Возобновление сессии (RFC 5077) пропускает и обмен ключами, и проверку:
 * сервер узнаёт нас по билету, выданному в прошлый раз. Билет живёт
 * в памяти приложения и до перезапуска; на диск он не ложится — это
 * такой же ключ, как и всё остальное.
 *
 * OpenSSL сам клиентские сессии не хранит: их надо забрать из обратного
 * вызова и подставить перед следующим рукопожатием.
 */
static NSMutableDictionary *gSessions = nil;     // «узел:порт» → SSL_SESSION *
static NSLock *gSessionLock = nil;
static int gOwnerIndex = -1;                     // ex_data: чьё это соединение

/// Сколько узлов помним.
///
/// Шестьдесят четыре, потому что именно столько их и бывает: раздача
/// картинок у ВКонтакте размазана по десяткам имён вида sun9-25,
/// sun1-86, sun7-14, и за один проход по ленте их набирается под сотню.
/// С прежними двумя десятками список выбрасывался целиком по нескольку
/// раз за минуту, и возобновлять было нечего. Сам билет весит сотни
/// байт — держать их полсотни дешевле одного лишнего рукопожатия.
static const NSUInteger VKTlsSessionLimit = 64;

static int VKTlsKeepSession(SSL *ssl, SSL_SESSION *session);

@implementation VKTls {
    NSString *_host;
    uint16_t  _port;
    int       _socket;
    SSL      *_ssl;
}

@synthesize protocolName = _protocolName;
@synthesize cipherName = _cipherName;
@synthesize peerSubject = _peerSubject;
@synthesize peerIssuer = _peerIssuer;

#pragma mark - Подготовка библиотеки

/**
 * Корни доверия — свои, из связки.
 *
 * Хозяйство VK разложено по разным удостоверяющим центрам, и ни один
 * из них не годится для старых iOS:
 *
 *   api.vk.ru, vk.ru, oauth.vk.ru   ← Let's Encrypt YR1/YR2 ← ISRG Root YR
 *   sun*.userapi.com, psv*          ← HARICA DV TLS RSA     ← HARICA TLS RSA
 *   (фотографии, документы)                                   Root CA 2021
 *   cs*.vkuseraudio.net             ← GlobalSign ECC OV 2018 ← GlobalSign
 *   (музыка)                                                   ECC Root R5
 *   vk.com, m.vk.com                ← Google Trust WR1      ← GTS Root R1
 *
 * Про музыку это выяснилось дорогой ценой: пока в связке лежали только
 * ISRG и HARICA, каждая песня молча не скачивалась — проверка цепочки
 * обрывалась на неизвестном GlobalSign, и в журнале это выглядело как
 * «не скачалось». Поэтому теперь в связке и корни раздающих серверов,
 * а не только те, которыми удостоверяется само API.
 *
 * ISRG Root YR выпущен в 2025 году и подписан ещё и старым ISRG Root X1 —
 * поэтому в связке лежат оба: цепочка должна дойти до самоподписанного
 * корня, иначе OpenSSL отвечает «unable to get issuer certificate».
 *
 * Проверить связку целиком можно, не собирая приложение:
 * tools/verify-roots.sh обходит все хосты, куда оно ходит, и каждый
 * должен пройти проверку ровно этими корнями.
 *
 * Системное хранилище остаётся в стороне намеренно. На iOS 5 оно застыло
 * в 2011 году: часть корней оттуда отозвана, часть протухла по сроку,
 * а новых там не появится никогда.
 *
 * Обратная сторона: когда VK сменит удостоверяющий центр, приложение
 * перестанет ходить в сеть, пока не обновят связку. Это видно сразу
 * и написано в журнале открытым текстом — в отличие от «доверяем всему,
 * что скажет система», где однажды отваливается половина запросов
 * и непонятно, почему.
 */
static int VKTlsLoadRoots(SSL_CTX *ctx) {
    X509_STORE *store = SSL_CTX_get_cert_store(ctx);
    if (store == NULL) return 0;

    NSArray *files = [[NSBundle mainBundle] pathsForResourcesOfType:@"der"
                                                        inDirectory:@"certs"];
    int loaded = 0;

    for (NSString *path in files) {
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (data.length == 0) continue;

        const unsigned char *bytes = (const unsigned char *)data.bytes;
        X509 *cert = d2i_X509(NULL, &bytes, (long)data.length);
        if (cert == NULL) {
            NSLog(@"[VK2U/TLS] не разобрался корень %@", [path lastPathComponent]);
            continue;
        }

        if (X509_STORE_add_cert(store, cert)) loaded++;
        X509_free(cert);
    }

    return loaded;
}

+ (void)prepare {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SSL_library_init();
        SSL_load_error_strings();

        // TLS_client_method — «любая версия, договоримся по ходу».
        // Нижняя граница задаётся отдельно: TLS 1.2. Ниже сервер VK и сам
        // не пойдёт, а клиент, предлагающий в 2026 году протокол
        // из девяностых, сам себя объявляет подозрительным.
        gContext = SSL_CTX_new(TLS_client_method());
        if (gContext == NULL) {
            NSLog(@"[VK2U/TLS] не создался контекст");
            return;
        }

        SSL_CTX_set_min_proto_version(gContext, TLS1_2_VERSION);

        SSL_CTX_set_verify(gContext, SSL_VERIFY_PEER, NULL);
        SSL_CTX_set_verify_depth(gContext, 6);

        // Сжатие TLS выключено: оно давно признано опасным (CRIME),
        // и современные клиенты его не предлагают — а мы хотим выглядеть
        // современным клиентом.
        SSL_CTX_set_options(gContext, SSL_OP_NO_COMPRESSION);

        // Набор шифров — как у нынешних мобильных приложений. Порядок здесь
        // такая же примета клиента, как и User-Agent: по нему сервер отличает
        // настоящее приложение от самописного не хуже, чем по заголовкам.
        SSL_CTX_set_cipher_list(gContext,
            "ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:"
            "ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:"
            "ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305:"
            "ECDHE-RSA-AES128-SHA256:ECDHE-RSA-AES128-SHA:AES128-GCM-SHA256");

        SSL_CTX_set_ciphersuites(gContext,
            "TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256");

        // Клиентские сессии храним сами (см. gSessions): своего хранилища
        // для клиента у OpenSSL нет, а NO_INTERNAL_STORE избавляет
        // от лишней работы внутри библиотеки.
        gSessions = [[NSMutableDictionary alloc] init];
        gSessionLock = [[NSLock alloc] init];
        gOwnerIndex = SSL_get_ex_new_index(0, NULL, NULL, NULL, NULL);

        SSL_CTX_set_session_cache_mode(gContext,
                                       SSL_SESS_CACHE_CLIENT | SSL_SESS_CACHE_NO_INTERNAL_STORE);
        SSL_CTX_sess_set_new_cb(gContext, VKTlsKeepSession);

        gRootsLoaded = VKTlsLoadRoots(gContext);
        NSLog(@"[VK2U/TLS] OpenSSL %s, корней загружено: %d",
              OpenSSL_version(OPENSSL_VERSION), gRootsLoaded);

        if (gRootsLoaded == 0) {
            NSLog(@"[VK2U/TLS] ВНИМАНИЕ: ни одного корня — проверки сертификатов провалятся");
        }
    });
}

+ (NSString *)libraryDescription {
    [self prepare];
    return [NSString stringWithFormat:@"%s, корней: %d",
            OpenSSL_version(OPENSSL_VERSION), gRootsLoaded];
}

#pragma mark - Возобновление сессий

/// Под каким именем помним сессию этого узла.
- (NSString *)sessionKey {
    return [NSString stringWithFormat:@"%@:%u", _host, (unsigned)_port];
}

/**
 * Забрать выданный сервером билет.
 *
 * Зовётся самой библиотекой, когда сервер прислал новую сессию. В TLS 1.3
 * это случается уже после рукопожатия, отдельным сообщением, — потому
 * билет и забирается отсюда, а не сразу после SSL_connect: там его ещё нет.
 *
 * Единица в ответе значит «ссылку забрали себе»: освобождать её теперь
 * наше дело.
 */
static int VKTlsKeepSession(SSL *ssl, SSL_SESSION *session) {
    VKTls *owner = (__bridge VKTls *)SSL_get_ex_data(ssl, gOwnerIndex);
    if (owner == nil) return 0;

    [VKTls keepSession:session forKey:[owner sessionKey]];
    return 1;
}

+ (void)keepSession:(SSL_SESSION *)session forKey:(NSString *)key {
    if (session == NULL || key.length == 0) return;

    [gSessionLock lock];

    // Список разросся — выбрасываем его целиком. Разбирать, какая сессия
    // нужнее, не стоит труда: худшее, что случится, — одно лишнее
    // рукопожатие, а вести учёт давности ради этого незачем.
    if (gSessions.count >= VKTlsSessionLimit) {
        for (NSString *name in gSessions) {
            SSL_SESSION_free((SSL_SESSION *)[[gSessions objectForKey:name] pointerValue]);
        }
        [gSessions removeAllObjects];
    }

    NSValue *before = [gSessions objectForKey:key];
    if (before != nil) SSL_SESSION_free((SSL_SESSION *)[before pointerValue]);

    [gSessions setObject:[NSValue valueWithPointer:session] forKey:key];

    [gSessionLock unlock];
}

/// Билет для этого узла, если он есть. Возвращается со своей ссылкой —
/// освобождать её вызывающему.
+ (SSL_SESSION *)sessionForKey:(NSString *)key {
    if (key.length == 0) return NULL;

    [gSessionLock lock];

    SSL_SESSION *session = (SSL_SESSION *)[[gSessions objectForKey:key] pointerValue];
    if (session != NULL) SSL_SESSION_up_ref(session);

    [gSessionLock unlock];

    return session;
}

/// Забыть всё — например, когда меняется тумблер «принимать любые
/// сертификаты»: сессия, согласованная без проверки, не должна
/// пережить его выключение.
+ (void)forgetSessions {
    [gSessionLock lock];

    for (NSString *name in gSessions) {
        SSL_SESSION_free((SSL_SESSION *)[[gSessions objectForKey:name] pointerValue]);
    }
    [gSessions removeAllObjects];

    [gSessionLock unlock];
}

#pragma mark - Жизненный цикл

- (id)initWithHost:(NSString *)host port:(uint16_t)port {
    self = [super init];
    if (self) {
        _host = [host copy];
        _port = port;
        _socket = -1;
    }
    return self;
}

- (void)dealloc {
    [self close];
}

- (void)close {
    if (_ssl != NULL) {
        // Одного вызова достаточно: дожидаться ответного «до свидания»
        // незачем — соединение мы и так закрываем.
        SSL_shutdown(_ssl);
        SSL_free(_ssl);
        _ssl = NULL;
    }
    if (_socket >= 0) {
        close(_socket);
        _socket = -1;
    }
}

#pragma mark - Ошибки

static NSError *VKTlsMakeError(VKTlsErrorCode code, NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    // Словарь собирается методом, а не литералом @{…}: под литералом лежит
    // dictionaryWithObjects:forKeys:count: из iOS 6, и на «пятёрке» это
    // «unrecognized selector» ровно в тот миг, когда что-то пошло не так.
    NSDictionary *info = [NSDictionary dictionaryWithObject:text
                                                     forKey:NSLocalizedDescriptionKey];
    return [NSError errorWithDomain:VKTlsErrorDomain code:code userInfo:info];
}

/// Последняя ошибка OpenSSL человеческими словами. Очередь надо разгребать
/// до конца: иначе следующая операция увидит чужую запись и объяснит
/// происходящее совершенно неверно.
static NSString *VKTlsOpenSSLError(void) {
    NSMutableArray *lines = [NSMutableArray array];
    unsigned long code;

    while ((code = ERR_get_error()) != 0) {
        char buffer[256];
        ERR_error_string_n(code, buffer, sizeof(buffer));
        [lines addObject:[NSString stringWithUTF8String:buffer]];
    }

    return lines.count > 0 ? [lines componentsJoinedByString:@"; "] : @"нет подробностей";
}

#pragma mark - Соединение

/**
 * Подключение с тайм-аутом: сокет переводится в неблокирующий режим,
 * connect возвращает управление сразу, а ждём мы на select.
 *
 * Без этого приложение на плохой связи замирает до системного тайм-аута,
 * а он на iOS около минуты с четвертью — за это время человек успевает
 * решить, что всё сломалось.
 */
static int VKTlsConnectWithTimeout(struct addrinfo *address, NSTimeInterval timeout) {
    int fd = socket(address->ai_family, address->ai_socktype, address->ai_protocol);
    if (fd < 0) return -1;

    int flags = fcntl(fd, F_GETFL, 0);
    fcntl(fd, F_SETFL, flags | O_NONBLOCK);

    // Мелкие пакеты отправляем сразу, не дожидаясь попутчиков: запросы к API
    // короткие, и задержка Нейгла добавила бы к каждому до двухсот
    // миллисекунд на ровном месте.
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));

    // Обрыв соединения не должен убивать процесс сигналом.
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));

    if (connect(fd, address->ai_addr, address->ai_addrlen) == 0) {
        fcntl(fd, F_SETFL, flags);
        return fd;
    }

    if (errno != EINPROGRESS) {
        close(fd);
        return -1;
    }

    fd_set writable;
    FD_ZERO(&writable);
    FD_SET(fd, &writable);

    struct timeval tv;
    tv.tv_sec = (time_t)timeout;
    tv.tv_usec = (suseconds_t)((timeout - (NSTimeInterval)tv.tv_sec) * 1000000);

    if (select(fd + 1, NULL, &writable, NULL, &tv) <= 0) {
        close(fd);
        return -1;
    }

    // select сказал «можно писать», но это ещё не значит «подключено»:
    // так же он ведёт себя и при отказе. Настоящий ответ лежит в SO_ERROR.
    int soError = 0;
    socklen_t length = sizeof(soError);
    if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &length) < 0 || soError != 0) {
        close(fd);
        return -1;
    }

    fcntl(fd, F_SETFL, flags);
    return fd;
}

/**
 * Просьба к прокси соединить нас с узлом — метод CONNECT.
 *
 * Дальше по этому же сокету пойдёт обычное рукопожатие TLS, и прокси
 * будет просто переливать байты. Charles на этом месте вклинивается
 * и показывает содержимое, подменив сертификат своим, — потому рядом
 * и нужен тумблер «принимать любые сертификаты».
 *
 * Ответ читается побайтно до пустой строки. Это медленно, но здесь
 * читается сотня байт один раз за соединение, а чтение с запасом
 * рисковало бы захватить начало рукопожатия.
 */
- (BOOL)tunnelThroughProxy:(NSError **)error {
    NSString *request = [NSString stringWithFormat:
        @"CONNECT %@:%u HTTP/1.1\r\nHost: %@:%u\r\nProxy-Connection: keep-alive\r\n\r\n",
        _host, (unsigned)_port, _host, (unsigned)_port];

    NSData *data = [request dataUsingEncoding:NSUTF8StringEncoding];

    if (send(_socket, data.bytes, data.length, 0) < 0) {
        if (error) *error = VKTlsMakeError(VKTlsErrorConnect, @"прокси не принял запрос");
        return NO;
    }

    NSMutableData *answer = [NSMutableData data];
    char byte = 0;

    while (answer.length < 2048) {
        ssize_t got = recv(_socket, &byte, 1, 0);
        if (got <= 0) break;

        [answer appendBytes:&byte length:1];

        const char *bytes = (const char *)answer.bytes;
        NSUInteger length = answer.length;

        if (length >= 4 && strncmp(bytes + length - 4, "\r\n\r\n", 4) == 0) break;
    }

    NSString *head = [[NSString alloc] initWithData:answer encoding:NSISOLatin1StringEncoding];

    if ([head rangeOfString:@" 200"].location == NSNotFound) {
        NSString *first = [[head componentsSeparatedByString:@"\r\n"] objectAtIndex:0];

        NSLog(@"[VK2U/TLS] прокси отказал: %@", first);
        if (error) *error = VKTlsMakeError(VKTlsErrorConnect, @"прокси отказал: %@", first);

        return NO;
    }

    return YES;
}

- (BOOL)connectWithTimeout:(NSTimeInterval)timeout error:(NSError **)error {
    [VKTls prepare];

    if (gContext == NULL) {
        if (error) *error = VKTlsMakeError(VKTlsErrorHandshake, @"криптография не поднялась");
        return NO;
    }

    // --- разрешение имени ---
    //
    // Имя разрешается системным getaddrinfo, то есть тем DNS, который выдал
    // сети маршрутизатор. Свой адрес сервера имён не зашивается: он сломал бы
    // сети, где узлы разрешаются во внутренние адреса, и спрятал бы
    // настоящую причину отказа.

    NSDate *started = [NSDate date];

    // Через прокси идём не к узлу, а к самому прокси: имя узла уйдёт ему
    // же в запросе CONNECT. Нужно это для отладки — посмотреть свой трафик
    // в Charles, потому что настройки Wi-Fi на наш сокет не действуют.
    NSString *proxyHost = [VKSettings proxyHost];
    NSInteger proxyPort = [VKSettings proxyPort];

    BOOL throughProxy = (proxyHost.length > 0 && proxyPort > 0);

    NSString *dialHost = throughProxy ? proxyHost : _host;
    uint16_t dialPort = throughProxy ? (uint16_t)proxyPort : _port;

    struct addrinfo hints;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;          // и IPv4, и IPv6
    hints.ai_socktype = SOCK_STREAM;

    // AI_ADDRCONFIG — не спрашивать адреса того семейства, которого на
    // устройстве нет. Без него резолвер в сети без IPv6 всё равно ходит
    // за AAAA и ждёт своего тайм-аута: на старых iOS это лишние секунды
    // молчания перед каждым подключением.
    hints.ai_flags = AI_ADDRCONFIG;

    struct addrinfo *list = NULL;
    NSString *portText = [NSString stringWithFormat:@"%u", (unsigned)dialPort];

    int rc = getaddrinfo(dialHost.UTF8String, portText.UTF8String, &hints, &list);
    if (rc != 0 || list == NULL) {
        NSLog(@"[VK2U/TLS] %@: имя не разрешилось за %.1f с — %s",
              dialHost, -[started timeIntervalSinceNow], gai_strerror(rc));
        if (error) *error = VKTlsMakeError(VKTlsErrorResolve, @"не разрешилось имя %@: %s",
                                           dialHost, gai_strerror(rc));
        return NO;
    }

    // --- сокет ---

    NSDate *connecting = [NSDate date];

    for (struct addrinfo *a = list; a != NULL; a = a->ai_next) {
        _socket = VKTlsConnectWithTimeout(a, timeout);
        if (_socket >= 0) break;
    }
    freeaddrinfo(list);

    if (_socket < 0) {
        NSLog(@"[VK2U/TLS] %@:%u: сокет не открылся за %.1f с",
              dialHost, (unsigned)dialPort, -[connecting timeIntervalSinceNow]);
        if (error) *error = VKTlsMakeError(VKTlsErrorConnect, @"не подключился к %@:%u",
                                           dialHost, (unsigned)dialPort);
        return NO;
    }

    // Дальше работаем блокирующе, но с тайм-аутом на каждой операции —
    // иначе молчащий сервер держал бы поток вечно.
    [self setReadTimeout:timeout];

    struct timeval tv;
    tv.tv_sec = (time_t)timeout;
    tv.tv_usec = 0;
    setsockopt(_socket, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    // --- прокси ---

    if (throughProxy && ![self tunnelThroughProxy:error]) {
        return NO;
    }

    // --- рукопожатие ---

    _ssl = SSL_new(gContext);
    if (_ssl == NULL) {
        if (error) *error = VKTlsMakeError(VKTlsErrorHandshake, @"SSL_new: %@",
                                           VKTlsOpenSSLError());
        return NO;
    }

    SSL_set_fd(_ssl, _socket);

    // Чьё это соединение — чтобы обратный вызов знал, под каким именем
    // запоминать выданный сервером билет.
    SSL_set_ex_data(_ssl, gOwnerIndex, (__bridge void *)self);

    // Билет от прошлого разговора с этим узлом. Небезопасный режим
    // сессий не копит и не берёт: сессия без проверки сертификата
    // не должна достаться проверяемому соединению.
    if (!_insecure) {
        SSL_SESSION *known = [[self class] sessionForKey:[self sessionKey]];

        if (known != NULL) {
            SSL_set_session(_ssl, known);
            SSL_SESSION_free(known);     // SSL_set_session берёт свою ссылку
        }
    }

    // Имя узла в расширении SNI. Без него сервер, держащий на одном адресе
    // сотни имён, не поймёт, чей сертификат показывать, и покажет чужой —
    // а мы его не примем.
    SSL_set_tlsext_host_name(_ssl, _host.UTF8String);

    if (_insecure) {
        // Отладочный тумблер из настроек: шифруем, но не удостоверяем.
        SSL_set_verify(_ssl, SSL_VERIFY_NONE, NULL);
    } else {
        // Имя узла для проверки сертификата — это отдельная работа: цепочка
        // может быть безупречной, но выписанной на другой домен.
        X509_VERIFY_PARAM *param = SSL_get0_param(_ssl);
        X509_VERIFY_PARAM_set_hostflags(param, X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS);
        if (!X509_VERIFY_PARAM_set1_host(param, _host.UTF8String, 0)) {
            if (error) *error = VKTlsMakeError(VKTlsErrorHandshake,
                                               @"не задалось имя для проверки");
            return NO;
        }
    }

    // ALPN: говорим, что умеем HTTP/1.1. Современные клиенты это расширение
    // шлют всегда, и его отсутствие — заметная примета. Просить h2 не станем:
    // своей реализации HTTP/2 у нас нет. Настоящее приложение VK ходит
    // по HTTP/2, и это единственное расхождение, которое видно со стороны
    // сервера; на разбор запроса оно не влияет.
    static const unsigned char alpn[] = { 8, 'h','t','t','p','/','1','.','1' };
    SSL_set_alpn_protos(_ssl, alpn, sizeof(alpn));

    NSDate *shaking = [NSDate date];

    if (SSL_connect(_ssl) != 1) {
        long verify = SSL_get_verify_result(_ssl);
        NSString *details = VKTlsOpenSSLError();

        NSLog(@"[VK2U/TLS] %@: рукопожатие не вышло за %.1f с (errno %d, проверка %ld)",
              _host, -[shaking timeIntervalSinceNow], errno, verify);

        if (verify != X509_V_OK) {
            if (error) *error = VKTlsMakeError(VKTlsErrorCertificate,
                                               @"сертификат не принят: %s (%ld)",
                                               X509_verify_cert_error_string(verify), verify);
        } else {
            if (error) *error = VKTlsMakeError(VKTlsErrorHandshake,
                                               @"рукопожатие не состоялось: %@", details);
        }
        return NO;
    }

    _protocolName = [NSString stringWithUTF8String:SSL_get_version(_ssl)];
    _cipherName = [NSString stringWithUTF8String:SSL_CIPHER_get_name(SSL_get_current_cipher(_ssl))];

    NSLog(@"[VK2U/TLS] %@:%u — %@, %@%@ (всего %.1f с)", _host, (unsigned)_port,
          _protocolName, _cipherName,
          (SSL_session_reused(_ssl) ? @", сессия прежняя" : @""),
          -[started timeIntervalSinceNow]);

    X509 *peer = SSL_get_peer_certificate(_ssl);
    if (peer != NULL) {
        char line[512];

        X509_NAME_oneline(X509_get_subject_name(peer), line, sizeof(line));
        _peerSubject = [NSString stringWithUTF8String:line];

        X509_NAME_oneline(X509_get_issuer_name(peer), line, sizeof(line));
        _peerIssuer = [NSString stringWithUTF8String:line];

        X509_free(peer);
    }

    return YES;
}

- (void)setReadTimeout:(NSTimeInterval)timeout {
    if (_socket < 0) return;

    struct timeval tv;
    tv.tv_sec = (time_t)timeout;
    tv.tv_usec = (suseconds_t)((timeout - (NSTimeInterval)tv.tv_sec) * 1000000);
    setsockopt(_socket, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
}

#pragma mark - Обмен

- (NSInteger)writeBytes:(const void *)bytes length:(NSUInteger)length error:(NSError **)error {
    if (_ssl == NULL) {
        if (error) *error = VKTlsMakeError(VKTlsErrorIO, @"соединение закрыто");
        return -1;
    }

    NSUInteger sent = 0;

    while (sent < length) {
        int written = SSL_write(_ssl, (const char *)bytes + sent, (int)(length - sent));
        if (written <= 0) {
            int reason = SSL_get_error(_ssl, written);

            // WANT_READ при записи — не ошибка, а пересогласование ключей:
            // библиотеке нужно прочитать ответ сервера, прежде чем
            // продолжить. Сокет блокирующий, так что просто пробуем снова.
            if (reason == SSL_ERROR_WANT_READ || reason == SSL_ERROR_WANT_WRITE) continue;

            if (error) *error = VKTlsMakeError(VKTlsErrorIO, @"обрыв при отправке: %@",
                                               VKTlsOpenSSLError());
            return -1;
        }
        sent += (NSUInteger)written;
    }

    return (NSInteger)sent;
}

- (NSInteger)readBytes:(void *)buffer maxLength:(NSUInteger)length error:(NSError **)error {
    if (_ssl == NULL) {
        if (error) *error = VKTlsMakeError(VKTlsErrorIO, @"соединение закрыто");
        return -1;
    }

    while (1) {
        errno = 0;
        int got = SSL_read(_ssl, buffer, (int)length);
        if (got > 0) return got;

        int reason = SSL_get_error(_ssl, got);

        // Тайм-аут на сокете: данных пока нет, но соединение живо.
        if ((reason == SSL_ERROR_SYSCALL || reason == SSL_ERROR_WANT_READ)
            && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            return VKTlsReadTimedOut;
        }

        // Ноль означает конец: либо сервер попрощался по правилам
        // (ZERO_RETURN), либо просто закрыл соединение (SYSCALL без ошибки).
        if (reason == SSL_ERROR_ZERO_RETURN) return 0;
        if (reason == SSL_ERROR_SYSCALL && errno == 0) return 0;

        if (reason == SSL_ERROR_WANT_READ || reason == SSL_ERROR_WANT_WRITE) continue;

        if (error) *error = VKTlsMakeError(VKTlsErrorIO, @"обрыв при чтении: %@",
                                           VKTlsOpenSSLError());
        return -1;
    }
}

@end
