//
//  VKUserCell.h
//  VK2U — строка с человеком или сообществом: аватарка, имя, подпись.
//
//  Одна ячейка на списки друзей, участников, сообществ и результатов поиска:
//  во всех них строка устроена одинаково.
//

#import <UIKit/UIKit.h>

@class VKUser;

@interface VKUserCell : UITableViewCell

+ (CGFloat)height;

/// `detail` — что писать второй строкой. Пусто — строка будет одна,
/// а имя встанет посередине.
- (void)fillWithUser:(VKUser *)user detail:(NSString *)detail;

/// Значок справа: «в сети», Android, Apple. Пусто — ничего.
- (void)setPresenceIcon:(NSString *)iconName;

@end
