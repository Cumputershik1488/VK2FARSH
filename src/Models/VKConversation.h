//
//  VKConversation.h
//  VK2U — строка в списке диалогов.
//
//  Ответ messages.getConversations устроен как пара: отдельно сама беседа
//  (кто, сколько непрочитанных, отключены ли уведомления) и отдельно её
//  последнее сообщение. Здесь они сведены вместе — списку нужно и то, и то.
//

#import <Foundation/Foundation.h>

@class VKMessage;
@class VKUser;

@interface VKConversation : NSObject

@property (nonatomic, assign) long long peerId;

/// Собеседник или сообщество. У групповой беседы — nil: там своё название
/// и своя картинка.
@property (nonatomic, strong) VKUser *peer;

@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *photo;

@property (nonatomic, strong) VKMessage *lastMessage;

/// Автор последнего сообщения — в беседе перед текстом рисуется его аватарка.
@property (nonatomic, strong) VKUser *lastSender;

@property (nonatomic, assign) NSInteger unreadCount;
@property (nonatomic, assign) BOOL muted;
@property (nonatomic, assign) BOOL isGroupChat;

/// Наше сообщение дочитано собеседником — в списке это отмечается галочкой.
@property (nonatomic, assign) BOOL lastReadByPeer;

+ (NSArray *)conversationsFromResponse:(NSDictionary *)response;

/// Строка справа: время последнего сообщения.
- (NSString *)dateText;

@end
