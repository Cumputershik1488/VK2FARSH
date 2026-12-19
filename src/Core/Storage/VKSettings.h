//
//  VKSettings.h
//  VK2U — настройки приложения.
//
//  Всё, что не секрет, лежит в NSUserDefaults. Токен доступа — не здесь,
//  а в связке ключей (VKKeychain): NSUserDefaults — это обычный plist
//  в песочнице, читаемый с устройства кем угодно.
//

#import <Foundation/Foundation.h>

@interface VKSettings : NSObject

/// Отключить проверку сертификата — только чтобы посмотреть свой же трафик
/// в Charles. По умолчанию выключено; в интерфейсе спрятано в «О приложении».
+ (BOOL)insecureTlsAllowed;
+ (void)setInsecureTlsAllowed:(BOOL)allowed;

/**
 * Прокси для отладки — тот самый Charles на настольном компьютере.
 *
 * Свой сокет мимо системы означает и то, что настройки Wi-Fi → HTTP-прокси
 * на приложение не действуют: посмотреть собственный трафик нечем. Поэтому
 * адрес прокси задаётся здесь, в самом приложении, и соединение идёт
 * через CONNECT (см. VKTls.m).
 *
 * Пустой адрес — прокси выключен. Чтобы Charles смог заглянуть внутрь TLS,
 * рядом нужно включить «Принимать любые сертификаты»: он подменяет
 * сертификат сервера своим.
 */
+ (NSString *)proxyHost;
+ (void)setProxyHost:(NSString *)host;

+ (NSInteger)proxyPort;
+ (void)setProxyPort:(NSInteger)port;

/// Показывать ли в списке диалогов сообщения из сообществ.
+ (BOOL)showCommunityChats;
+ (void)setShowCommunityChats:(BOOL)show;

/// Загружать картинки в переписке автоматически. На iPhone 4 с EDGE
/// это не всегда благо, поэтому выключается.
+ (BOOL)loadImagesAutomatically;
+ (void)setLoadImagesAutomatically:(BOOL)load;

/// Отмечать диалог прочитанным при открытии.
+ (BOOL)markAsRead;
+ (void)setMarkAsRead:(BOOL)mark;

/// Оформление в духе iOS 6 — градиенты, капсулы, тиснение. Само по себе
/// ничего не перекрашивает: читает это VKTheme (см. VKTheme.h).
+ (BOOL)skeuomorphic;
+ (void)setSkeuomorphic:(BOOL)on;

/**
 * Качество видео — высота кадра: 144, 240, 360, 480, 720, 1080.
 *
 * С него начинается показ любой записи. Менять его можно и не заходя
 * сюда: у проигрывателя на странице записи есть своя кнопка, и выбранное
 * ею запоминается здесь же — спрашивать одно и то же при каждом открытии
 * записи было бы навязчиво.
 *
 * Выбранного числа может у записи и не быть — тогда берётся ближайшее
 * меньшее (см. VKVideo.h).
 */
+ (NSInteger)videoQuality;
+ (void)setVideoQuality:(NSInteger)quality;

/// Человеческое имя качества: 480 → «480p».
+ (NSString *)nameForVideoQuality:(NSInteger)quality;

/// Все качества, которые приложение предлагает выбрать, — от меньшего
/// к большему.
+ (NSArray *)videoQualities;

/**
 * Запасной шаблон ссылки для QR-кода.
 *
 * Обычно он не нужен: ссылку отдаёт сам сервер полем `auth_url` в ответе
 * auth.getAuthCode (см. VKAuth.h), и приложение кодирует именно её.
 * Шаблон остаётся на случай, если сервер однажды перестанет её присылать
 * или пришлёт в виде, который родное приложение не узнаёт: тогда достаточно
 * расшифровать любым сканером настоящий QR-код и вписать сюда его вид,
 * поставив %@ на место кода. Пересобирать приложение для этого не нужно.
 */
+ (NSString *)qrLinkTemplate;
+ (void)setQrLinkTemplate:(NSString *)template;
+ (NSString *)defaultQrLinkTemplate;

/// Собрать ссылку для QR-кода по шаблону.
+ (NSString *)qrLinkForAuthCode:(NSString *)code;

@end
