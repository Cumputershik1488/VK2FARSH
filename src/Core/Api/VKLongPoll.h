//
//  VKLongPoll.h
//  VK2U — длинный опрос: сервер сам сообщает о новых сообщениях.
//
//  Как это устроено у ВКонтакте. Метод messages.getLongPollServer выдаёт
//  адрес, ключ и отметку времени; дальше клиент ходит на этот адрес обычным
//  GET и ждёт ответа до двадцати пяти секунд. Если за это время ничего
//  не случилось, сервер отвечает пустым списком и той же отметкой, и запрос
//  повторяется.
//
//  Так это и выглядит в дампе настоящего приложения:
//
//    GET /ruim310674350?act=a_check&key=…&ts=1765856036&wait=25&mode=106&version=1
//
//  Почему не свой поток с уведомлениями: без сертификата разработчика
//  push-уведомления не получить вовсе, а это единственный способ узнать
//  о новом сообщении, пока приложение открыто.
//
//  Соединение держится на выделенной очереди и закрывается, когда приложение
//  уходит в фон: в фоне его всё равно обрывает система, а чтение
//  из оборванного сокета будит процесс попусту.
//

#import <Foundation/Foundation.h>

/// Пришло новое сообщение. В userInfo: peerId, messageId, fromId, text,
/// outgoing — всё, чего хватает списку диалогов, чтобы обновиться
/// без похода на сервер.
extern NSString *const VKLongPollMessageNotification;

/// Сменились счётчики непрочитанного — боковое меню перерисовывает цифры.
extern NSString *const VKLongPollCountersNotification;

/// Собеседник набирает текст. В userInfo: peerId, а у записи голосового
/// ещё и voice = YES.
extern NSString *const VKLongPollTypingNotification;

/// Сообщение отредактировали. В userInfo: messageId, peerId, text.
extern NSString *const VKLongPollMessageEditedNotification;

/// Сообщение удалили (или вернули). В userInfo: messageId, peerId,
/// restored — NO у удаления, YES у возврата.
extern NSString *const VKLongPollMessageDeletedNotification;

/// Сообщения прочитаны до messageId. В userInfo: peerId, messageId,
/// outgoing — чьи именно прочли: наши или собеседника.
extern NSString *const VKLongPollReadNotification;

/// Переписку очистили целиком. В userInfo: peerId.
extern NSString *const VKLongPollChatClearedNotification;

/// Человек вошёл или вышел. В userInfo: userId, online, application.
extern NSString *const VKLongPollOnlineNotification;

/// Входящий звонок. В userInfo: peerId.
extern NSString *const VKLongPollCallNotification;

@interface VKLongPoll : NSObject

+ (VKLongPoll *)shared;

- (void)start;
- (void)stop;

@end
