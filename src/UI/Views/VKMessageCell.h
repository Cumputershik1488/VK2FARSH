//
//  VKMessageCell.h
//  VK2U — пузырь с сообщением.
//
//  Высота считается заранее и тем же кодом, что раскладывает содержимое:
//  UITableView спрашивает высоту у делегата задолго до того, как соберёт
//  ячейку, и если эти два расчёта разойдутся хоть на точку, текст начнёт
//  обрезаться на последней строке.
//

#import <UIKit/UIKit.h>

@class VKMessage;

@interface VKMessageCell : UITableViewCell

/// Высота строки с этим сообщением при такой ширине таблицы.
+ (CGFloat)heightForMessage:(VKMessage *)message width:(CGFloat)width;

/// `showSender` — рисовать ли аватарку и имя автора (нужно только в беседах).
- (void)fillWithMessage:(VKMessage *)message
             senderName:(NSString *)senderName
            senderPhoto:(NSString *)senderPhoto
             showSender:(BOOL)showSender;

/// По нажатию на вложение — открыть его. Ставится экраном переписки.
@property (nonatomic, copy) void (^onAttachmentTap)(NSInteger index);

/// Долгое нажатие по пузырю — меню действий с сообщением.
@property (nonatomic, copy) void (^onLongPress)(void);

@end
