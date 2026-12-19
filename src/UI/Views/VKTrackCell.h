//
//  VKTrackCell.h
//  VK2U — строка списка музыки.
//
//  Отдельная ячейка, а не UITableViewCellStyleSubtitle, ради обложки:
//  у стандартной картинка слева одна и та же высота со строкой, поверх
//  неё ничего не положишь, а нам нужно рисовать на обложке значок
//  проигрывания у той записи, что звучит сейчас.
//

#import <UIKit/UIKit.h>

@class VKAttachment;

@interface VKTrackCell : UITableViewCell

+ (CGFloat)height;

/// `playing` — эта запись сейчас звучит, `paused` — она же на паузе.
///
/// Скачанное и недоступное определяет ячейка сама: и то и другое видно
/// по самой записи, а списку об этом думать незачем.
- (void)fillWithTrack:(VKAttachment *)track playing:(BOOL)playing paused:(BOOL)paused;

@end
