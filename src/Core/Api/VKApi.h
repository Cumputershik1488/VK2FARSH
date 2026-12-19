//
//  VKApi.h
//  VK2U — вызовы методов VK API.
//
//  Запрос уходит POST-формой на https://api.vk.ru/method/<имя>, ответ —
//  JSON вида {"response": …} или {"error": {…}}. Всё, что общее для любого
//  вызова (токен, версия, язык, опознаватель устройства), дописывается здесь.
//
//  Про подпись. В дампе настоящего приложения почти каждый запрос несёт
//  ещё и поле `sig` — подпись параметров ключом сессии. Ключ этот выдаётся
//  при входе по паролю и в ответе на вход по QR-коду не приходит вовсе,
//  так что воспроизвести подпись мы не можем и не пытаемся: сервер принимает
//  запросы и без неё. Если однажды перестанет — это будет ошибка с кодом 4,
//  и в журнале она появится открытым текстом.
//

#import <Foundation/Foundation.h>

extern NSString *const VKApiErrorDomain;

/// Ошибки VK, на которые приложение отвечает не просто показом текста.
typedef NS_ENUM(NSInteger, VKApiKnownError) {
    VKApiErrorAuthFailed = 5,       // токен протух или отозван — показываем вход
    VKApiErrorTooManyRequests = 6,  // больше трёх запросов в секунду — повторяем сами
    VKApiErrorCaptcha = 14,         // нужна капча — честно говорим, что не умеем
    VKApiErrorAccessDenied = 15
};

/// `response` — то, что лежало под ключом "response": словарь, массив,
/// число или строка. Разбирать его — дело вызывающего.
typedef void (^VKApiHandler)(id response, NSError *error);

@interface VKApi : NSObject

+ (VKApi *)shared;

/// Версия API. 5.131 — последняя, где ответы ещё имеют вид, разобранный
/// в дампе, и при этом доступны все нужные методы.
+ (NSString *)version;

/// Асинхронный вызов: работа в фоне, ответ — на главной очереди.
/// `params` может быть nil.
- (void)call:(NSString *)method
      params:(NSDictionary *)params
  completion:(VKApiHandler)completion;

/// Синхронный вызов — для фоновых занятий вроде LongPoll.
/// Звать с главной очереди нельзя.
- (id)callSync:(NSString *)method
        params:(NSDictionary *)params
         error:(NSError **)error;

/**
 * То же, но без токена пользователя и без опознавателя устройства.
 *
 * Так ходит продление входа (auth.refreshTokens) у приложения для Android:
 * в дампе vkmp3refresh.har у запроса нет ни access_token, ни device_id.
 * Токен там не просто лишний — он вреден: протухший токен сервер
 * проверяет раньше обменного и отвечает ошибкой 1117 «Access token
 * has expired», так и не взглянув на то, чем продлеваются.
 */
- (id)callSyncWithoutToken:(NSString *)method
                    params:(NSDictionary *)params
                     error:(NSError **)error;

/// То же, но с заголовком Authorization: Bearer — так ходят методы входа,
/// у которых токена пользователя ещё нет.
- (id)callSync:(NSString *)method
        params:(NSDictionary *)params
        bearer:(NSString *)bearer
         error:(NSError **)error;

/// Разбор произвольного JSON-ответа VK (используется ещё и LongPoll).
+ (id)parseJson:(NSData *)data error:(NSError **)error;

/// Человеческое описание ошибки — то, что показывается на экране.
+ (NSString *)describeError:(NSError *)error;

/**
 * Протух ли токен — в отличие от «сессию закрыли».
 *
 * Обе беды приходят одной ошибкой 5, и различить их можно только
 * по тексту. У протухшего он такой:
 *
 *     User authorization failed: access_token has expired.
 *
 * А у закрытой сессии — «invalid session», «user revoked access»
 * и подобное. Разница важная: протухший токен меняется на свежий
 * молча, а закрытую сессию продлевать нельзя и незачем — человека
 * выгнали с другого устройства, и его надо честно попросить войти
 * заново.
 */
+ (BOOL)isExpiredTokenError:(NSError *)error;

/// Своя ошибка в том же домене — чтобы экраны разбирали их одинаково.
+ (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message;

@end
