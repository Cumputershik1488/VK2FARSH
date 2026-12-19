//
//  VKSession.h
//  VK2U — кто вошёл и чем он представляется серверу.
//
//  Один объект на всё приложение: токен доступа, номер страницы и
//  опознаватель устройства. Токен лежит в связке ключей, остальное —
//  в настройках.
//

#import <Foundation/Foundation.h>

/// Рассылается, когда вход состоялся или слетел. Интерфейс на это
/// переключает корневой экран.
extern NSString *const VKSessionChangedNotification;

@interface VKSession : NSObject

+ (VKSession *)current;

@property (nonatomic, copy) NSString *accessToken;
@property (nonatomic, assign) long long userId;

/**
 * Обменный токен — им продлевается вход, когда токен доступа протух.
 *
 * Выдаёт его `auth.getExchangeToken` (виден в дампе: ответ
 * `users_exchange_tokens[].common_token`, строка вида `vk1.a.…`).
 * Живёт он дольше обычного токена, и по нему сервер отдаёт новый,
 * не спрашивая ни пароля, ни QR-кода.
 *
 * Лежит рядом с токеном доступа, в связке ключей: он такой же ключ
 * от аккаунта, и хранить его в настройках нельзя.
 */
@property (nonatomic, copy) NSString *exchangeToken;

/// Имя и аватарка — для шапки бокового меню. Обновляются при запуске,
/// но показать что-то надо и до ответа сервера.
@property (nonatomic, copy) NSString *userName;
@property (nonatomic, copy) NSString *userPhoto;

/**
 * Опознаватель устройства.
 *
 * Вид взят из дампа: шестнадцать шестнадцатеричных знаков, двоеточие,
 * ещё тридцать два — так VK для Android склеивает ANDROID_ID с чем-то
 * своим. Сервер сверяет его между `oauth/get_anonym_token` и
 * `auth.getAuthCodeStatus`: если в середине входа он поменяется,
 * ожидание подтверждения оборвётся «недопустимым состоянием сессии».
 *
 * Поэтому он рождается один раз и переживает перезапуск. Сбрасывается
 * только вместе с выходом из аккаунта.
 */
@property (nonatomic, readonly) NSString *deviceId;

- (BOOL)isAuthorized;

/// Запомнить токен и номер страницы; рассылает VKSessionChangedNotification.
- (void)signInWithToken:(NSString *)token userId:(long long)userId;

/// Подменить токен доступа, оставив всё прочее: так продлевается вход
/// по обменному токену. Уведомления о смене сессии нет намеренно —
/// для экранов ничего не изменилось, аккаунт тот же.
- (void)replaceAccessToken:(NSString *)token;

/// Забыть всё: токен, имя, опознаватель устройства и кэш картинок.
- (void)signOut;

@end
