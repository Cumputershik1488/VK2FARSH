//
//  VKTabStrip.h
//  VK2U — полоса вкладок под заголовком.
//
//  Такая есть в «Ответах», «Друзьях», «Сообществах» и «Видео»: синяя полоса
//  с названиями и белой чертой под выбранным. UISegmentedControl сюда
//  не годится — он выглядит совсем иначе и не умеет ни такой ширины,
//  ни подчёркивания.
//

#import <UIKit/UIKit.h>

@interface VKTabStrip : UIView

+ (CGFloat)height;

- (id)initWithTitles:(NSArray *)titles;

/// Названия можно менять на ходу: во «Друзьях» в них стоят числа,
/// которые приходят вместе со списком.
- (void)setTitles:(NSArray *)titles;

@property (nonatomic, assign) NSInteger selectedIndex;
@property (nonatomic, copy) void (^onSelect)(NSInteger index);

@end
