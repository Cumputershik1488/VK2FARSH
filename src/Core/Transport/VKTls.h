//
//  VKTls.h
//  VK2U — защищённое соединение поверх сокета, на своей криптографии.
//
//  Перенесено из «Ловит», где тот же слой решает ту же беду.
//
//  Зачем. Всё, что здесь есть, система умеет и сама — но по-своему в каждой
//  версии, а на iOS 5 не умеет вовсе того, что нужно:
//
//    * api.vk.ru согласовывает TLS 1.3 и ниже TLS 1.2 не опускается;
//      Secure Transport на iOS 5 знает максимум TLS 1.0 и предлагает шифры
//      на SHA-1 и RC4 — сервер отвечает на них handshake failure;
//    * сертификаты VK выписаны Let's Encrypt через ISRG Root YR (2025 год)
//      и HARICA TLS RSA Root CA 2021 — ни одного из этих корней в хранилище
//      iOS 5–9 нет и не появится;
//    * SNI на старых версиях отправляется не всегда, а api.vk.ru держит
//      на одном адресе сотни имён и без SNI показывает чужой сертификат.
//
//  Любой из трёх пунктов сам по себе означает «приложение не соединяется».
//  Поэтому криптография своя: OpenSSL 1.1.1, статикой, по срезу
//  на архитектуру, с корнями из связки (Resources/certs/*.der).
//
//  Побочная выгода: разговор с сервером выглядит одинаково на всех версиях
//  системы — тот же набор шифров, тот же порядок, то же расширение SNI
//  и ALPN. Набор шифров — такая же примета клиента, как User-Agent, и теперь
//  она не меняется от того, на каком телефоне запущено приложение.
//
//  Цена: пакет тяжелеет на пару мегабайт, и HTTP пришлось написать руками
//  (VKHttp) — NSURLConnection неразрывно связан с Secure Transport,
//  подставить ему свой транспорт нельзя.
//
//  Работает синхронно и блокирующе, и это сделано нарочно: асинхронность
//  здесь была бы третьей по счёту — у сокета своя, у OpenSSL своя,
//  у вызывающего своя, — а нужна ровно одна. Звать с главной очереди нельзя.
//

#import <Foundation/Foundation.h>

extern NSString *const VKTlsErrorDomain;

typedef NS_ENUM(NSInteger, VKTlsErrorCode) {
    VKTlsErrorResolve = 1,      // имя не разрешилось
    VKTlsErrorConnect,          // сокет не подключился
    VKTlsErrorHandshake,        // рукопожатие не состоялось
    VKTlsErrorCertificate,      // сертификат не принят
    VKTlsErrorIO                // обрыв или тайм-аут при обмене
};

/// Возврат из чтения, когда данных пока нет, а соединение живо.
extern const NSInteger VKTlsReadTimedOut;

@interface VKTls : NSObject

/// Один раз за запуск: инициализация библиотеки и загрузка вшитых корней.
/// Звать можно сколько угодно, сработает первый раз.
+ (void)prepare;

/// Строка вида «OpenSSL 1.1.1w, корней: 3» — показывается в «О приложении».
+ (NSString *)libraryDescription;

/**
 * Забыть согласованные сессии TLS.
 *
 * Приложение помнит билеты, выданные серверами, и второй раз к тому же
 * узлу идёт коротким рукопожатием — это заметно на видео, где соединений
 * сразу несколько. Забывать их нужно там, где меняются правила проверки:
 * сессия, согласованная с выключенной проверкой сертификата, не должна
 * пережить её включение.
 */
+ (void)forgetSessions;

- (id)initWithHost:(NSString *)host port:(uint16_t)port;

/// Отладочный режим «любой сертификат». Цепочка не проверяется вовсе —
/// соединение остаётся шифрованным, но беззащитным к перехвату. Включается
/// только из настроек и только затем, чтобы посмотреть трафик в Charles.
@property (nonatomic, assign) BOOL insecure;

/// Подключается и проводит рукопожатие. Тайм-аут общий на обе операции.
- (BOOL)connectWithTimeout:(NSTimeInterval)timeout error:(NSError **)error;

/// Тайм-аут ожидания данных при чтении. Ноль — ждать сколько придётся.
- (void)setReadTimeout:(NSTimeInterval)timeout;

- (NSInteger)writeBytes:(const void *)bytes length:(NSUInteger)length error:(NSError **)error;

/// Больше нуля — прочитано; ноль — сервер закрыл соединение;
/// `VKTlsReadTimedOut` — данных пока нет; минус один — ошибка.
- (NSInteger)readBytes:(void *)buffer maxLength:(NSUInteger)length error:(NSError **)error;

- (void)close;

/// Заполняются после успешного рукопожатия — по ним видно, о чём именно
/// договорились, и это первое, что нужно смотреть при разборе отказов.
@property (nonatomic, readonly) NSString *protocolName;   // TLSv1.3
@property (nonatomic, readonly) NSString *cipherName;     // TLS_AES_128_GCM_SHA256
@property (nonatomic, readonly) NSString *peerSubject;    // CN=vkontakte.ru
@property (nonatomic, readonly) NSString *peerIssuer;

@end
