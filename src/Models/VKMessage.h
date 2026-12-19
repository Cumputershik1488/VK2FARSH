//
//  VKMessage.h
//  VK2U — сообщение в переписке.
//

#import <Foundation/Foundation.h>

@class VKUser;

@interface VKMessage : NSObject

@property (nonatomic, assign) long long messageId;
@property (nonatomic, assign) long long conversationMessageId;
@property (nonatomic, assign) long long peerId;
@property (nonatomic, assign) long long fromId;

@property (nonatomic, assign) NSTimeInterval date;
@property (nonatomic, copy) NSString *text;

@property (nonatomic, assign) BOOL outgoing;
@property (nonatomic, assign) BOOL unread;

/// Отправляется прямо сейчас: ячейка рисуется приглушённой, пока сервер
/// не подтвердит. Без этого сообщение появляется с задержкой в полсекунды,
/// и человек успевает нажать «отправить» второй раз.
@property (nonatomic, assign) BOOL sending;
@property (nonatomic, assign) BOOL failed;

@property (nonatomic, strong) NSArray *attachments;   // VKAttachment

/// Пересланные — только счётчиком и первой строкой: разворачивать дерево
/// пересылок на экране в 320 точек некуда.
@property (nonatomic, assign) NSInteger forwardedCount;
@property (nonatomic, copy) NSString *forwardedPreview;

/// Ответ на сообщение.
@property (nonatomic, copy) NSString *replyPreview;

/// Служебное сообщение: «пригласил в беседу», «сменил название». Для них
/// рисуется не пузырь, а строчка посередине.
@property (nonatomic, copy) NSString *serviceText;

+ (VKMessage *)messageFromJson:(NSDictionary *)json peers:(NSDictionary *)peers;

/// Что показать в списке диалогов: текст, а если его нет — вид вложения.
- (NSString *)previewText;

@end
