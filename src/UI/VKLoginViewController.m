//
//  VKLoginViewController.m
//

#import "VKLoginViewController.h"
#import "VKScanViewController.h"
#import "VKAuth.h"
#import "VKApi.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKAboutViewController.h"

@interface VKLoginViewController () <UIAlertViewDelegate>
@end

@implementation VKLoginViewController {
    VKAuth *_auth;

    UIScrollView *_scroll;
    UIImageView *_mark;
    UILabel *_headline;
    UILabel *_steps;
    UIButton *_scanButton;
    UIButton *_manualButton;
    UILabel *_status;
    UIActivityIndicatorView *_spinner;

    UIAlertView *_manualAlert;
    BOOL _waiting;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Вход";
    self.view.backgroundColor = [UIColor whiteColor];

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"О программе"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(openAbout)];

    _scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_scroll];

    _mark = [[UIImageView alloc] initWithFrame:CGRectZero];
    _mark.image = [VKIcons iconNamed:@"search" size:64.0 color:[VKTheme blue]];
    _mark.contentMode = UIViewContentModeCenter;
    [_scroll addSubview:_mark];

    _headline = [[UILabel alloc] initWithFrame:CGRectZero];
    _headline.text = @"Вход по QR-коду";
    _headline.font = [UIFont boldSystemFontOfSize:22.0];
    _headline.textColor = [VKTheme primaryText];
    _headline.textAlignment = NSTextAlignmentCenter;
    [_scroll addSubview:_headline];

    // Порядок шагов написан ровно тот, что происходит на самом деле:
    // код показывает та сторона, где вход уже выполнен.
    _steps = [[UILabel alloc] initWithFrame:CGRectZero];
    _steps.text = @"1. Откройте vk.ru на компьютере, где вы уже вошли\n"
                   "2. Нажмите «Вход по QR-коду»\n"
                   "3. Наведите на код камеру\n"
                   "4. Подтвердите вход в браузере";
    _steps.font = [VKTheme bodyFont];
    _steps.textColor = [VKTheme secondaryText];
    _steps.numberOfLines = 0;
    [_scroll addSubview:_steps];

    _scanButton = [self buttonWithTitle:@"Сканировать код" filled:YES
                                 action:@selector(startScanning)];
    _manualButton = [self buttonWithTitle:@"Ввести код вручную" filled:NO
                                   action:@selector(enterManually)];

    _status = [[UILabel alloc] initWithFrame:CGRectZero];
    _status.font = [VKTheme subtitleFont];
    _status.textColor = [VKTheme primaryText];
    _status.textAlignment = NSTextAlignmentCenter;
    _status.numberOfLines = 0;
    [_scroll addSubview:_status];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                UIActivityIndicatorViewStyleGray];
    [_scroll addSubview:_spinner];

    // Камеры может не быть вовсе — на iPad первого поколения. Тогда
    // остаётся ввод руками, и нечего показывать кнопку, которая откроет
    // чёрный прямоугольник.
    if (![VKScanViewController cameraAvailable]) {
        _scanButton.hidden = YES;
        _status.text = @"Камеры на этом устройстве нет — код можно ввести вручную";
    }
}

- (UIButton *)buttonWithTitle:(NSString *)title filled:(BOOL)filled action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:16.0];
    button.layer.cornerRadius = 6.0;

    if (filled) {
        button.backgroundColor = [VKTheme blue];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    } else {
        button.backgroundColor = [VKTheme pageBackground];
        [button setTitleColor:[VKTheme blue] forState:UIControlStateNormal];
    }

    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:button];

    return button;
}

#pragma mark - Раскладка

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    [self layoutContent];
}

/// Раскладка руками: Autolayout появился в iOS 6, а нижняя граница здесь 5.0.
- (void)layoutContent {
    CGFloat width = self.view.bounds.size.width;

    /*
     * Содержимое живёт колонкой посередине, а не во всю ширину.
     *
     * На iPad кнопка «Сканировать код» во все 768 точек выглядит нелепо,
     * а четыре строчки порядка действий расползаются так, что взгляду
     * не за что зацепиться. Четыреста двадцать точек — обычная ширина
     * читаемой колонки; на iPhone столько и есть, так что там ничего
     * не меняется.
     */
    CGFloat available = MIN(width - 48.0, 420.0);
    CGFloat padding = (width - available) / 2.0;
    CGFloat y = [VKTheme topInsetForViewController:self] + 28.0;

    _mark.frame = CGRectMake(0, y, width, 64);
    y += 76;

    _headline.frame = CGRectMake(padding, y, available, 28);
    y += 40;

    CGSize stepsSize = [_steps.text sizeWithFont:_steps.font
                               constrainedToSize:CGSizeMake(available, 400)
                                   lineBreakMode:NSLineBreakByWordWrapping];
    _steps.frame = CGRectMake(padding, y, available, stepsSize.height);
    y += stepsSize.height + 28;

    if (!_scanButton.hidden) {
        _scanButton.frame = CGRectMake(padding, y, available, 46);
        y += 56;
    }

    _manualButton.frame = CGRectMake(padding, y, available, 44);
    y += 56;

    _spinner.center = CGPointMake(width / 2.0, y + 10);
    y += _waiting ? 32 : 0;

    CGSize statusSize = [_status.text sizeWithFont:_status.font
                                 constrainedToSize:CGSizeMake(available, 200)
                                     lineBreakMode:NSLineBreakByWordWrapping];
    _status.frame = CGRectMake(padding, y, available, MAX(statusSize.height, 20));
    y += MAX(statusSize.height, 20) + 24;

    _scroll.contentSize = CGSizeMake(width, y);
}

#pragma mark - Сканирование

- (void)startScanning {
    VKScanViewController *scanner = [[VKScanViewController alloc] init];

    __weak VKLoginViewController *weakSelf = self;

    scanner.onCode = ^(NSString *text) {
        VKLoginViewController *screen = weakSelf;
        if (screen == nil) return;

        [screen.navigationController popToViewController:screen animated:YES];
        [screen signInWithCode:text];
    };

    [self.navigationController pushViewController:scanner animated:YES];
}

- (void)enterManually {
    _manualAlert = [[UIAlertView alloc] initWithTitle:@"Код входа"
                                              message:@"Тридцать два знака из ссылки "
                                                       "под QR-кодом"
                                             delegate:self
                                    cancelButtonTitle:@"Отмена"
                                    otherButtonTitles:@"Войти", nil];

    _manualAlert.alertViewStyle = UIAlertViewStylePlainTextInput;
    [_manualAlert textFieldAtIndex:0].autocapitalizationType = UITextAutocapitalizationTypeNone;
    [_manualAlert textFieldAtIndex:0].autocorrectionType = UITextAutocorrectionTypeNo;

    [_manualAlert show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)index {
    if (alertView != _manualAlert || index != 1) return;

    [self signInWithCode:[alertView textFieldAtIndex:0].text];
}

#pragma mark - Вход

- (void)signInWithCode:(NSString *)code {
    [_auth cancel];
    _auth = [[VKAuth alloc] init];

    _waiting = YES;
    _status.text = @"Передаём код…";
    [_spinner startAnimating];
    [self layoutContent];

    __weak VKLoginViewController *weakSelf = self;

    [_auth startWithScannedCode:code onWaiting:^{
        VKLoginViewController *screen = weakSelf;
        if (screen == nil) return;

        [screen showWaiting];
    } onFinish:^(BOOL signedIn, NSError *error) {
        VKLoginViewController *screen = weakSelf;
        if (screen == nil) return;

        [screen finishedSignedIn:signedIn error:error];
    }];
}

- (void)showWaiting {
    // Самая важная надпись на экране: без неё человек стоит с телефоном
    // и не знает, что теперь очередь браузера.
    _status.text = @"Код принят. Подтвердите вход в браузере";
    [self layoutContent];
}

- (void)finishedSignedIn:(BOOL)signedIn error:(NSError *)error {
    _waiting = NO;
    [_spinner stopAnimating];

    if (signedIn) {
        // Дальше всё делает делегат приложения: он слушает смену сессии
        // и меняет корневой экран целиком.
        _status.text = @"Готово";
    } else {
        _status.text = [VKApi describeError:error];
    }

    [self layoutContent];
}

- (void)openAbout {
    [self.navigationController pushViewController:[[VKAboutViewController alloc] init]
                                         animated:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];

    // Уходя с экрана насовсем, ожидание прекращаем. Переход в сканер
    // не в счёт — оттуда мы вернёмся.
    if ([self.navigationController.viewControllers containsObject:self]) return;
    [_auth cancel];
}

- (void)dealloc {
    [_auth cancel];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    return orientation != UIInterfaceOrientationPortraitUpsideDown;
}

@end
