//
//  VKListViewController.h
//  VK2U — общий предок экранов-списков.
//
//  Все списки в приложении устроены одинаково: сначала крутится колесо,
//  потом появляются строки, снизу подгружаются следующие, сверху работает
//  протяжка для обновления, а при отказе сети показывается не пустой экран,
//  а причина и кнопка «Ещё раз».
//
//  Всё это написано здесь один раз. Наследнику остаётся сказать, откуда
//  брать строки и как их рисовать.
//
//  Протяжка для обновления написана своя: UIRefreshControl появился
//  в iOS 6, а нижняя граница здесь 5.0.
//

#import <UIKit/UIKit.h>

@interface VKListViewController : UIViewController <UITableViewDataSource, UITableViewDelegate>

@property (nonatomic, readonly) UITableView *tableView;

/// Строки. Наследник читает их в cellForRow, а меняет — только через reload.
@property (nonatomic, strong) NSMutableArray *items;

/// Есть ли что подгружать снизу.
@property (nonatomic, assign) BOOL hasMore;

/// Сколько строк просить за раз.
@property (nonatomic, assign) NSInteger pageSize;

/// Показывать ли кнопку меню слева. По умолчанию да; у экранов, открытых
/// вглубь, вместо неё системная «назад».
@property (nonatomic, assign) BOOL showsMenuButton;

/// Перечитать с начала.
- (void)reload;

#pragma mark - Для наследников

/// Откуда брать строки. Вызывать completion обязательно — иначе список
/// навсегда останется с колесом.
- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion;

/// Что написать, когда строк нет вовсе.
- (NSString *)emptyMessage;

/// Позвать после того, как строки пришли, — для экранов с шапкой.
- (void)itemsDidChange;

/// Оформлять ли строки в духе iOS 6 (см. VKTheme, applyListRowStyleTo:).
/// По умолчанию да. Списки карточек и плиток — лента, стена, снимки
/// альбома — и диалоги со своей подсветкой непрочитанного отвечают NO
/// и оформляют себя сами.
- (BOOL)usesRowStyle;

/// Насколько опустить содержимое сверх полосы заголовка. Экраны с полосой
/// вкладок возвращают её высоту: полоса живёт поверх таблицы, и список
/// должен начинаться под ней.
- (CGFloat)additionalTopInset;

/// Кнопка-гамбургер слева, открывающая меню. Наследник может добавить свои
/// кнопки справа.
- (void)installMenuButton;

@end
