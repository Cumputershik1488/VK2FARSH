//
//  VKDrawerController.h
//  VK2U — выдвижное меню слева.
//
//  Так устроен ВКонтакте для Android, и от него здесь взят и вид, и повадки:
//  меню выезжает по кнопке в левом верхнем углу и по протяжке от края,
//  содержимое при этом сдвигается вправо и затемняется.
//
//  Своё, а не готовое: контейнерные контроллеры (addChildViewController
//  и вся их семья) появились в iOS 5 — и на ней же работают с оговорками,
//  а нужно здесь ровно одно — два вида рядом и жест между ними.
//

#import <UIKit/UIKit.h>

@interface VKDrawerController : UIViewController

- (id)initWithMenuController:(UIViewController *)menu;

/// Что показано справа. Всегда завёрнуто в UINavigationController —
/// внутри разделов есть переходы вглубь.
@property (nonatomic, readonly) UINavigationController *contentController;

/// Само меню — то, что передано при создании.
@property (nonatomic, readonly) UIViewController *menuController;

/// Открыт ли ящик.
@property (nonatomic, readonly) BOOL menuVisible;

/// Поставить раздел. Прежний стек переходов отбрасывается: возвращаться
/// из «Музыки» в «Друзей» кнопкой «назад» никто не ждёт.
- (void)showSection:(UIViewController *)controller;

- (void)openMenu;
- (void)closeMenu;
- (void)toggleMenu;

@end
