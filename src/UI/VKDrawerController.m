//
//  VKDrawerController.m
//

#import "VKDrawerController.h"
#import "VKTheme.h"
#import "VKNavigationController.h"

/// Сколько содержимое сдвигается вправо. У ВКонтакте меню не выезжает
/// на весь экран: справа остаётся полоска, за которую видно, что под ним.
static const CGFloat VKDrawerMenuWidth = 264.0;

/// Насколько темнеет содержимое под открытым меню.
static const CGFloat VKDrawerDimming = 0.4;

static const NSTimeInterval VKDrawerDuration = 0.25;

@interface VKDrawerController () <UIGestureRecognizerDelegate>
@end

@implementation VKDrawerController {
    UIViewController *_menu;
    UINavigationController *_content;
    UIView *_dimmer;
    BOOL _visible;
}

- (id)initWithMenuController:(UIViewController *)menu {
    self = [super init];
    if (self) {
        _menu = menu;
    }
    return self;
}

- (UINavigationController *)contentController { return _content; }
- (BOOL)menuVisible { return _visible; }

- (UIViewController *)menuController { return _menu; }

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = [UIColor blackColor];

    // Меню лежит снизу и не двигается вовсе: ездит только содержимое.
    // Так делает и ВКонтакте, и это заметно дешевле — при протяжке
    // перерисовывается один вид, а не два.
    _menu.view.frame = CGRectMake(0, 0, VKDrawerMenuWidth, self.view.bounds.size.height);
    _menu.view.autoresizingMask = UIViewAutoresizingFlexibleHeight;

    [self addChildViewController:_menu];
    [self.view addSubview:_menu.view];
    [_menu didMoveToParentViewController:self];

    if (_content != nil) [self attachContent];

    // Протяжка от левого края — второй способ открыть меню. Жест висит
    // на всём содержимом, но срабатывает только у края: иначе он мешал бы
    // прокрутке списков вбок и качелькам в переписке.
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(handlePan:)];
    pan.delegate = self;
    [self.view addGestureRecognizer:pan];
}

#pragma mark - Содержимое

- (void)attachContent {
    _content.view.frame = self.view.bounds;
    _content.view.autoresizingMask = UIViewAutoresizingFlexibleWidth
                                   | UIViewAutoresizingFlexibleHeight;

    [self addChildViewController:_content];
    [self.view addSubview:_content.view];
    [_content didMoveToParentViewController:self];

    // Затемнение поверх содержимого. Оно же перехватывает нажатия: пока
    // меню открыто, тыкать в список за ним нельзя — можно только закрыть.
    _dimmer = [[UIView alloc] initWithFrame:_content.view.bounds];
    _dimmer.backgroundColor = [UIColor blackColor];
    _dimmer.alpha = 0.0;
    _dimmer.autoresizingMask = UIViewAutoresizingFlexibleWidth
                             | UIViewAutoresizingFlexibleHeight;
    _dimmer.userInteractionEnabled = NO;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(closeMenu)];
    [_dimmer addGestureRecognizer:tap];

    [_content.view addSubview:_dimmer];
}

- (void)showSection:(UIViewController *)controller {
    if (controller == nil) return;

    if (_content == nil) {
        _content = [[VKNavigationController alloc] initWithRootViewController:controller];
        [VKTheme applyToNavigationBar:_content.navigationBar];

        if ([self isViewLoaded]) [self attachContent];
    } else {
        [_content setViewControllers:[NSArray arrayWithObject:controller] animated:NO];
    }

    [self closeMenu];
}

#pragma mark - Открыть и закрыть

- (void)setMenuVisible:(BOOL)visible animated:(BOOL)animated {
    _visible = visible;

    CGFloat offset = visible ? VKDrawerMenuWidth : 0.0;

    // Пока меню открыто, содержимое не принимает нажатий — за него отвечает
    // затемнение. Без этого нажатие в список за меню и открывает раздел,
    // и закрывает меню разом.
    _dimmer.userInteractionEnabled = visible;

    void (^move)(void) = ^{
        CGRect frame = self.view.bounds;
        frame.origin.x = offset;
        _content.view.frame = frame;
        _dimmer.alpha = visible ? VKDrawerDimming : 0.0;
    };

    if (!animated) {
        move();
        return;
    }

    [UIView animateWithDuration:VKDrawerDuration
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:move
                     completion:NULL];
}

- (void)openMenu  { [self setMenuVisible:YES animated:YES]; }
- (void)closeMenu { [self setMenuVisible:NO animated:YES]; }

- (void)toggleMenu {
    [self setMenuVisible:!_visible animated:YES];
}

#pragma mark - Протяжка

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (![recognizer isKindOfClass:[UIPanGestureRecognizer class]]) return YES;

    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)recognizer;
    CGPoint velocity = [pan velocityInView:self.view];

    // Только горизонтальные движения: иначе жест перехватывал бы прокрутку
    // любого списка в приложении.
    if (fabs(velocity.x) < fabs(velocity.y)) return NO;

    CGPoint start = [pan locationInView:self.view];

    // Открывать — только от самого края. Закрывать — откуда угодно.
    if (!_visible && start.x > 32.0) return NO;

    return YES;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self.view];
    CGFloat base = _visible ? VKDrawerMenuWidth : 0.0;
    CGFloat offset = base + translation.x;

    if (offset < 0) offset = 0;
    if (offset > VKDrawerMenuWidth) offset = VKDrawerMenuWidth;

    if (pan.state == UIGestureRecognizerStateChanged) {
        CGRect frame = self.view.bounds;
        frame.origin.x = offset;
        _content.view.frame = frame;
        _dimmer.alpha = VKDrawerDimming * (offset / VKDrawerMenuWidth);
        return;
    }

    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled) {
        CGPoint velocity = [pan velocityInView:self.view];

        // Решает скорость, а не то, докуда дотянули: рывок пальцем — это
        // «открой», даже если палец прошёл всего четверть пути.
        BOOL open;
        if (fabs(velocity.x) > 500.0) {
            open = velocity.x > 0;
        } else {
            open = offset > VKDrawerMenuWidth / 2.0;
        }

        [self setMenuVisible:open animated:YES];
    }
}

#pragma mark - Повороты и полоса состояния

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    return orientation != UIInterfaceOrientationPortraitUpsideDown
        || UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad;
}

- (BOOL)shouldAutorotate { return YES; }

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) return UIInterfaceOrientationMaskAll;
    return UIInterfaceOrientationMaskAllButUpsideDown;
}

// Стиль полосы состояния на iOS 7+ спрашивали бы у корневого контроллера,
// а он у нас этот. Сейчас не спрашивают: в Info.plist выключено
// UIViewControllerBasedStatusBarAppearance, и стиль задаётся один раз
// на всё приложение (см. VKAppDelegate). Ответ оставлен на случай,
// если этот ключ однажды вернут: светлый — потому что полоса заголовка
// синяя.
- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

@end
