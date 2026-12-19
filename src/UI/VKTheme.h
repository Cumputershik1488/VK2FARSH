//
//  VKTheme.h
//  VK2U — оформление.
//
//  Ни один экран не красит себя сам. Причина не в чистоте ради чистоты:
//  приложение живёт от iOS 5 до нынешних, а UIKit за это время сменил
//  и вид полосы заголовка, и способ её красить, и то, откуда берётся отступ
//  сверху. Если каждый экран решает это сам, разница вылезает в одном месте
//  из десяти — и находится на чужом телефоне.
//
//  Здесь же спрятаны все проверки версии системы. В коде экранов их быть
//  не должно.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// Оформление сменилось: корневой экран собирается заново (см. VKAppDelegate).
extern NSString *const VKThemeDidChangeNotification;

@interface VKTheme : NSObject

#pragma mark - Оформление в духе iOS 6
//
// Две оси, как в «Ловите» (MAXTheme.h): где мы работаем — до iOS 7
// или после — и как хотим выглядеть — плоско или объёмно. Сочетаний
// четыре, и в двух из них система рисует нужное сама: объёмное до iOS 7
// и плоское после. Там мы ей не мешаем. Остальные два рисуем сами —
// но плоское до iOS 7 здесь не нужно: оно и так сделано раньше, — так что
// своя отрисовка включается ровно в одном случае: объёмный вид на iOS 7+.
//
// Кроме полосы заголовка, у приложения много своего — меню, пузыри,
// строка ввода. Эти рисуются нами всегда, и для них важен только выбор
// человека, а не система.
//
// Исключение — сама полоса и кнопки на ней: с макетом Figma (см. ниже)
// их подложки наши и на iOS 5–6. Системный блик по tintColor в цвета
// макета не попадал. Своя кнопка «назад» по-прежнему только на iOS 7+:
// на iOS 5–6 системная принимает нашу подложку как надо.

/// Выбрано ли оформление в духе iOS 6.
+ (BOOL)skeuomorphic;

/// Переключить. Сохраняет выбор, переставляет общее оформление
/// и рассылает VKThemeDidChangeNotification.
+ (void)setSkeuomorphic:(BOOL)on;

/// iOS 5–6: у полосы заголовка нет barTintColor, и объёмной её рисует
/// сама система. Проверка по наличию ключа, а не по номеру версии.
+ (BOOL)legacySystem;

/// Нужно ли рисовать объём самим — объёмный вид на iOS 7 и новее.
+ (BOOL)drawsOwnChrome;

/// Общее оформление через UIAppearance: подложки кнопок полосы,
/// подписи на них. Звать до постройки экранов и после каждой смены.
+ (void)applyAppearance;

/// Цвет светлее или темнее на `delta` — для градиентов: держать по три
/// оттенка на каждую заливку значит развести их при первой же правке.
+ (UIColor *)color:(UIColor *)color shiftedBy:(CGFloat)delta;

/// Вертикальный градиент с волосяной линией по краю: подложка полос.
/// `edge` — nil, если линия не нужна.
+ (UIImage *)gradientFrom:(UIColor *)top
                       to:(UIColor *)bottom
                   height:(CGFloat)height
                     edge:(UIColor *)edge
                 atBottom:(BOOL)atBottom;

/// Капсула с градиентом и рамкой — подложка кнопок в духе iOS 6.
/// Растягивается: годится на кнопку любой ширины.
+ (UIImage *)capsuleWithColor:(UIColor *)base
                       radius:(CGFloat)radius
                       height:(CGFloat)height
                      pressed:(BOOL)pressed;

/// Строка ввода внизу переписки: светлый градиент с тёмной линией
/// сверху — как в «Сообщениях» iOS 6. nil без оформления iOS 6.
+ (UIImage *)composerBackground;

/// Кнопка «Отправить» в синей капсуле — тоже оттуда.
+ (UIButton *)composerSendButton;

/**
 * Своя кнопка «назад» — в духе iOS 6 на iOS 7+, иначе ничего.
 *
 * Капсула с носом слева и подписью — именем прошлого экрана, а если
 * оно длинное, просто «Назад», как делала iOS 6. Экран, у которого
 * своя кнопка слева уже есть, не трогается.
 */
+ (void)installBackButtonOn:(UIViewController *)controller
                   previous:(UIViewController *)previous
                     target:(id)target
                     action:(SEL)action;

/**
 * Поставить кнопку слева на полосе.
 *
 * С iOS 7 у кнопки со своим видом поле от края экрана — 16 точек,
 * у iOS 6 было 5. В оформлении iOS 6 капсула «назад» и кнопка меню
 * от этого стояли заметно дальше от края, чем должны. Лечится пустым
 * элементом отрицательной ширины перед кнопкой — только там, где мы
 * рисуем сами; в остальных случаях поле системное.
 */
+ (void)setLeftItem:(UIBarButtonItem *)item forItem:(UINavigationItem *)navigationItem;

/// Поле от края экрана до кнопок полосы — как его ставит система
/// с учётом setLeftItem:forItem:. Нужно, чтобы заранее посчитать место
/// под заголовок (см. VKChatViewController).
+ (CGFloat)barEdgeMargin;

/// Кнопка-значок для полосы заголовка (меню, поиск). В духе iOS 6 —
/// в капсуле и с тенью, как системные кнопки тех лет; иначе — голый значок.
+ (UIBarButtonItem *)barButtonWithIcon:(NSString *)name target:(id)target action:(SEL)action;

/// Значок на тёмной подложке: светлый, с тёмной тенью над ним — так
/// в iOS 6 выглядели значки на полосах и в меню. Без оформления iOS 6 —
/// обычный плоский значок.
+ (UIImage *)embossedIconNamed:(NSString *)name size:(CGFloat)size color:(UIColor *)color;

/// Сгруппированная таблица. В духе iOS 6 на iOS 7+ — полосатый фон
/// и скруглённые блоки (см. applyToGroupedCell:…); иначе ничего.
+ (void)applyToGroupedTable:(UITableView *)table;

/// Строка сгруппированной таблицы: подложка блока с нужными скруглениями.
+ (void)applyToGroupedCell:(UITableViewCell *)cell
                 indexPath:(NSIndexPath *)indexPath
                     table:(UITableView *)table;

/// Надпись с вдавленной тенью — как подписи на кнопках iOS 6.
+ (void)embossLabel:(UILabel *)label onDark:(BOOL)dark;

/// Тёмное меню в духе iOS 6 — таким оно было у ВКонтакте тех лет:
/// ровный сланцевый фон, строки с тиснёными разделителями, выделенная —
/// синим градиентом.
+ (UIColor *)menuBackground;
+ (UIColor *)menuText;
+ (UIImage *)menuRowSelected:(BOOL)selected height:(CGFloat)height;

/// Плашка счётчика: капсула с градиентом, как счётчики iOS 6.
+ (UIImage *)badgeCapsule;

/**
 * Строка списка в духе iOS 6 — одна на все списки: музыку, видео,
 * друзей, документы, комментарии.
 *
 * Подложка — градиент с «вырезанным» разделителем (listRowHighlighted:),
 * нажатие — синий градиент iOS 6 с белыми буквами. Подписи, залитые
 * белым ради скорости прокрутки на iOS 5, становятся прозрачными:
 * иначе поверх градиента стояли бы белые прямоугольники.
 *
 * Звать из tableView:willDisplayCell:… — там ячейку красят с iOS 7,
 * и раньше этого места система перекрашивает её обратно. Без оформления
 * iOS 6 ничего не делает.
 */
+ (void)applyListRowStyleTo:(UITableViewCell *)cell;

/// Та же плашка другого цвета — серая у бесед с выключенным звуком.
+ (UIImage *)badgeCapsuleWithColor:(UIColor *)color;

/// Подложка строки списка в духе iOS 6: лёгкий градиент, светлая линия
/// сверху и серая снизу — разделитель «вырезан» в поверхности.
/// `highlighted` — подсвеченная строка (непрочитанный диалог).
+ (UIImage *)listRowHighlighted:(BOOL)highlighted height:(CGFloat)height;

#pragma mark - Макет Figma
//
// Лента и плеер в духе iOS 6 — по макету, который нарисовал для проекта
// друг автора («vk for cmp (clear)» в Figma). Цвета, тени, размеры
// и шрифты взяты из него как есть; действует только при оформлении
// в духе iOS 6.

/// Кнопка полосы заголовка: прямоугольная или остроносая «назад».
+ (UIImage *)barCapsuleBack:(BOOL)back pressed:(BOOL)pressed;

/// Helvetica Neue: 0 — обычная, 1 — средняя, 2 — жирная. Именно она,
/// а не системный шрифт: с iOS 9 системный — San Francisco, и макет
/// на нём выглядел бы уже не iOS 6.
+ (UIFont *)classicFontOfSize:(CGFloat)size weight:(NSInteger)weight;

/// Фон ленты: почти белый (#F9F9FA) в духе iOS 6, иначе pageBackground.
+ (UIColor *)feedBackground;

/// Светлая панель — шапка записи, верх и низ плеера. Картинка выше панели
/// на classicPanelShadow точек: снизу у неё тень за край.
+ (UIImage *)classicPanel;
+ (CGFloat)classicPanelShadow;

/// Кнопка под записью, 22 точки высотой. `active` — синяя, отмеченное
/// «нравится».
+ (UIImage *)classicButtonActive:(BOOL)active pressed:(BOOL)pressed;

/// Кнопки плеера в лунке — круглая и квадратная.
+ (UIImage *)classicRoundButtonSide:(CGFloat)side pressed:(BOOL)pressed;
+ (UIImage *)classicSquareButtonSide:(CGFloat)side pressed:(BOOL)pressed;

/// Дорожка ползунка (пройденная — синяя) и его бегунок.
+ (UIImage *)classicTrackFilled:(BOOL)filled;
+ (UIImage *)classicThumb;

#pragma mark - Цвета

+ (UIColor *)blue;             // #5181B8 — заголовок, кнопки, ссылки
+ (UIColor *)darkBlue;         // нажатое состояние
+ (UIColor *)lightBlue;        // подложка выделенной строки
+ (UIColor *)listBackground;   // белый под списками
+ (UIColor *)pageBackground;   // серый под карточками
+ (UIColor *)separator;
+ (UIColor *)primaryText;
+ (UIColor *)secondaryText;
+ (UIColor *)linkText;
+ (UIColor *)placeholderBackground;   // серый кружок вместо аватарки

// Тёмная шапка страницы — как в клиенте ВКонтакте тех же лет: синий
// прямоугольник с именем и плитками счётчиков, и уже под ним белая стена.
+ (UIColor *)headerBackground;
+ (UIColor *)headerBottom;            // низ заливки, чуть темнее верха
+ (UIColor *)headerTile;              // плитка счётчика
+ (UIColor *)headerButton;
+ (UIColor *)headerSecondaryText;

// Страница плеера — цвета из нашего клиента под Windows Phone 8.1
// (VKClient/App.xaml, кисти PhoneAudioPlayer*).
+ (UIColor *)playerBackground;
+ (UIColor *)playerPrimaryText;
+ (UIColor *)playerSecondaryText;
+ (UIColor *)playerArtworkBackground;
+ (UIColor *)playerArtworkGlyph;
+ (UIColor *)playerSliderTrack;
+ (UIColor *)miniPlayerBackground;

+ (UIColor *)chatBackground;
+ (UIColor *)incomingBubble;
+ (UIColor *)outgoingBubble;

#pragma mark - Шрифты
//
// Размеры в точках и не зависят от системного «размера текста»: динамический
// шрифт появился в iOS 7, а раскладка здесь на фреймах и считается заранее.

+ (UIFont *)titleFont;         // имя в списке
+ (UIFont *)bodyFont;          // текст сообщения, записи
+ (UIFont *)subtitleFont;      // подпись под именем
+ (UIFont *)smallFont;         // время, счётчики
+ (UIFont *)boldSubtitleFont;

#pragma mark - Размеры

+ (CGFloat)avatarSize;
+ (CGFloat)cellPadding;
+ (CGFloat)navigationBarHeight;

#pragma mark - Готовые части

/// Красит полосу заголовка в синий — по-разному на iOS 5–6 и на 7+.
+ (void)applyToNavigationBar:(UINavigationBar *)bar;

/// Заглушка вместо аватарки: серый кружок с силуэтом. Рисуется один раз
/// и раздаётся всем — ячеек с ней на экране бывает по десятку.
/// Картинка из набора Resources/art (перенос из клиента под Windows Phone).
/// nil, если такой нет, — тогда рисуется своя.
+ (UIImage *)artNamed:(NSString *)name;

/// Заглушка обложки песни: серый квадрат с нотой.
+ (UIImage *)trackPlaceholderWithSide:(CGFloat)side;

+ (UIImage *)avatarPlaceholder;
+ (UIImage *)communityPlaceholder;

/// Обрезает картинку в круг. Слой с cornerRadius на iOS 5 при прокрутке
/// заметно тормозит: каждая ячейка с ним рисуется вне экрана, а таких
/// на экране десяток.
+ (UIImage *)roundImage:(UIImage *)image side:(CGFloat)side;

/// Отступ сверху для содержимого под полосой заголовка. На iOS 7+ полоса
/// полупрозрачная и экран начинается под ней; раньше — сразу под ней.
+ (CGFloat)topInsetForViewController:(UIViewController *)controller;

/// Тонкая линия-разделитель шириной ровно в одну точку экрана.
+ (UIView *)separatorLineWithFrame:(CGRect)frame;

@end
