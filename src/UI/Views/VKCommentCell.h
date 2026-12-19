//
//  VKCommentCell.h
//  VK2U — комментарий: аватарка, имя, дата, текст и отметки «нравится».
//
//  Высота считается заранее и снаружи: таблица спрашивает её у каждой
//  строки до того, как строка появится, и держать ради этого ячейку
//  в памяти незачем.
//

#import <UIKit/UIKit.h>

@class VKComment;

@interface VKCommentCell : UITableViewCell

+ (CGFloat)heightForComment:(VKComment *)comment width:(CGFloat)width;

- (void)fillWithComment:(VKComment *)comment;

/// Нажали на вложение внутри комментария.
@property (nonatomic, copy) void (^onAttachment)(NSInteger index);

@end
