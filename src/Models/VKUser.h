//
//  VKUser.h
//  VK2U — человек или сообщество.
//
//  Один класс на двоих намеренно. Во ВКонтакте собеседником может быть
//  и то, и другое, а отличаются они номером: у сообществ он отрицательный.
//  Списки друзей, диалогов и авторов записей сплошь смешанные, и держать
//  два почти одинаковых класса значило бы писать каждую ячейку дважды.
//

#import <Foundation/Foundation.h>

@interface VKUser : NSObject

@property (nonatomic, assign) long long userId;       // у сообществ — со знаком минус
@property (nonatomic, assign) BOOL isCommunity;

@property (nonatomic, copy) NSString *firstName;
@property (nonatomic, copy) NSString *lastName;
@property (nonatomic, copy) NSString *photo;          // 100 точек, для списков
@property (nonatomic, copy) NSString *photoBig;       // 200 и больше, для страницы
@property (nonatomic, copy) NSString *status;
@property (nonatomic, copy) NSString *city;
@property (nonatomic, copy) NSString *domain;

@property (nonatomic, assign) BOOL online;
@property (nonatomic, assign) BOOL onlineMobile;

/// Приложение, из которого человек в сети: у VK это номер, и по нему
/// в списке друзей рисуется значок Android или Apple.
@property (nonatomic, assign) NSInteger onlineApp;

@property (nonatomic, assign) NSTimeInterval lastSeen;
@property (nonatomic, assign) NSInteger sex;          // 1 — женский, 2 — мужской

/// Счётчики со страницы. Ноль означает «не запрашивали», а не «нет ни одного»:
/// в списках они не приходят вовсе.
@property (nonatomic, assign) NSInteger friendsCount;
@property (nonatomic, assign) NSInteger followersCount;
@property (nonatomic, assign) NSInteger photosCount;
@property (nonatomic, assign) NSInteger videosCount;
@property (nonatomic, assign) NSInteger audiosCount;
@property (nonatomic, assign) NSInteger groupsCount;

@property (nonatomic, assign) BOOL isFriend;

/// Состояние дружбы, как его называет VK: 0 — никак, 1 — заявка от нас,
/// 2 — заявка к нам, 3 — друзья. Кнопке на странице нужно именно это,
/// а не просто «друг или нет»: у заявки своя надпись.
@property (nonatomic, assign) NSInteger friendStatus;

/// Сообщество: подписаны ли мы и можно ли ему писать. Оба приходят только
/// при явном запросе полей is_member и can_message.
@property (nonatomic, assign) BOOL isMember;
@property (nonatomic, assign) BOOL canMessage;

@property (nonatomic, copy) NSString *communityKind;  // «Открытая группа», «Публичная страница»

+ (VKUser *)userFromJson:(NSDictionary *)json;
+ (VKUser *)communityFromJson:(NSDictionary *)json;

/// Разбирает ответ с extended=1: массивы profiles и groups складываются
/// в один словарь «номер → VKUser», по которому потом ищут авторов.
+ (NSMutableDictionary *)peersFromProfiles:(NSArray *)profiles groups:(NSArray *)groups;

- (NSString *)displayName;

/// «Онлайн через Android», «Была в сети 3 часа назад» — строка под именем.
- (NSString *)presenceDescription;

@end
