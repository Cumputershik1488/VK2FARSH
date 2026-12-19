//
//  VKPostCell.h
//  VK2U — карточка записи в ленте.
//

#import <UIKit/UIKit.h>

@class VKPost;
@class VKAttachment;

@interface VKPostCell : UITableViewCell

+ (CGFloat)heightForPost:(VKPost *)post width:(CGFloat)width expanded:(BOOL)expanded;

- (void)fillWithPost:(VKPost *)post expanded:(BOOL)expanded;

/// Нажали на «Показать полностью».
@property (nonatomic, copy) void (^onExpand)(void);

/// Нажали на фотографию.
@property (nonatomic, copy) void (^onPhoto)(NSInteger index);

/// Нажали «Нравится».
@property (nonatomic, copy) void (^onLike)(void);

/// Нажали на кнопку комментариев. Раньше её нажатие не делало ничего:
/// кнопка была, а обработчика у неё не было.
@property (nonatomic, copy) void (^onComments)(void);

/// Нажали на автора.
@property (nonatomic, copy) void (^onAuthor)(void);

/// Нажали на ссылку в тексте записи.
@property (nonatomic, copy) void (^onLink)(NSString *address);

/// Нажали на строку вложения — песню, видеозапись, ссылку. Раньше такие
/// строки были просто рисунком, и нажатие на песню в ленте не делало
/// ничего: играть её можно было только из раздела «Музыка».
@property (nonatomic, copy) void (^onAttachment)(VKAttachment *attachment);

@end
