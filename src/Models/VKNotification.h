//
//  VKNotification.h
//  VK2U — строка на экране «Ответы».
//
//  Ответ notifications.get устроен пёстро: у каждого вида свой набор полей,
//  а список авторов и записей лежит отдельно. Здесь от него остаётся ровно
//  то, что видно на экране: кто, что сделал, когда и с какой картинкой.
//

#import <Foundation/Foundation.h>

@class VKUser;

@interface VKNotification : NSObject

@property (nonatomic, strong) VKUser *author;
@property (nonatomic, copy) NSString *text;        // «подписался на ваши обновления»
@property (nonatomic, copy) NSString *detail;      // текст записи или комментария
@property (nonatomic, assign) NSTimeInterval date;

/// Значок в углу аватарки: подписка, подарок, лайк, запись.
@property (nonatomic, copy) NSString *badge;

/// Картинка слева. Обычно это аватарка того, кто написал, но у новых
/// уведомлений автора как такового нет — там своя картинка на событие
/// (значок сообщества, обложка записи), и лежит она в самом уведомлении.
@property (nonatomic, copy) NSString *photoURL;

/// Куда ведёт нажатие — адрес на vk.ru из `action.url` (см. VKLinkRouter.h).
/// Есть только у нового вида; у старого идут на страницу автора.
@property (nonatomic, copy) NSString *address;

+ (NSArray *)notificationsFromResponse:(NSDictionary *)response;

@end
