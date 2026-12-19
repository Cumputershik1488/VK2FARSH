//
//  VKAppDelegate.m
//

#import "VKAppDelegate.h"
#import "VKDrawerController.h"
#import "VKMenuViewController.h"
#import "VKLoginViewController.h"
#import "VKTheme.h"
#import "VKNavigationController.h"
#import "VKTls.h"
#import "VKHttp.h"
#import "VKDevice.h"
#import "VKSession.h"
#import "VKAuth.h"
#import "VKLongPoll.h"
#import "VKAudioPlayer.h"
#import "VKVideoPlayer.h"
#import "VKStreamServer.h"

@implementation VKAppDelegate

+ (VKAppDelegate *)shared {
    return (VKAppDelegate *)[UIApplication sharedApplication].delegate;
}

- (BOOL)application:(UIApplication *)application
didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"];
    NSLog(@"[VK2U] запуск, сборка %@, система %@, устройство %@",
          version, [UIDevice currentDevice].systemVersion, [VKDevice model]);

    // Чем представляемся серверу — в журнал целиком: по этой строке видно
    // и модель, и опознаватель, если однажды понадобится их сверить.
    NSLog(@"[VK2U] представляюсь: %@", [VKHttp userAgent]);

    // Криптография поднимается сразу: загрузка корней из связки занимает
    // миллисекунды, но случается она в первом же сетевом запросе — то есть
    // на глазах у человека, ждущего экран входа.
    [VKTls prepare];

    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = [UIColor whiteColor];

    // Полоса состояния светлая на всём приложении: заголовок синий.
    //
    // Этот вызов работает на всех системах — в Info.plist у нас выключено
    // UIViewControllerBasedStatusBarAppearance, и с iOS 7 полосой тоже
    // распоряжается приложение, а не каждый экран по отдельности.
    // Почему так — написано там же, рядом с ключом.
    [application setStatusBarStyle:UIStatusBarStyleBlackOpaque];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(sessionChanged)
                                                 name:VKSessionChangedNotification
                                               object:nil];

    // Оформление кнопок задаётся прокси UIAppearance, а он действует только
    // на созданное после него, — поэтому до первого экрана.
    [VKTheme applyAppearance];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged)
                                                 name:VKThemeDidChangeNotification
                                               object:nil];

    [self showAppropriateRoot];
    [self.window makeKeyAndVisible];

    // Кнопки с запертого экрана и с гарнитуры приходят первому ответчику
    // и дальше вверх по цепочке. На iOS 5–6 цепочка до делегата доходит
    // не всегда, поэтому делегат встаёт первым ответчиком сам.
    [self becomeFirstResponder];

    return YES;
}

#pragma mark - Корневой экран

- (void)showAppropriateRoot {
    if ([[VKSession current] isAuthorized]) {
        VKMenuViewController *menu = [[VKMenuViewController alloc] init];
        self.drawer = [[VKDrawerController alloc] initWithMenuController:menu];
        menu.drawer = self.drawer;

        [self.drawer showSection:[VKMenuViewController controllerForSection:VKSectionNews]];

        self.window.rootViewController = self.drawer;

        [[VKLongPoll shared] start];

        // Есть ли обменный токен — пишем в журнал: когда у человека
        // слетает вход, это первое, что надо знать. Нет его — значит,
        // продлевать было нечем, и виноват не срок, а мы.
        NSLog(@"[VK2U/вход] обменный токен при запуске: %@",
              [VKSession current].exchangeToken.length > 0 ? @"есть" : @"нет");

        // Берём только если его нет. Приложение для Android берёт его
        // один раз, при входе, и потом годами пользуется тем же
        // (см. VKAuth.m). Нет его у тех, кто вошёл старой сборкой.
        [VKAuth ensureExchangeToken];

        // И сразу обновляем токен: обновлённому ВКонтакте отдаёт музыку
        // прямыми ссылками вместо плейлиста, который надо собирать самим.
        // Запрос синхронный, поэтому уходит с фоновой очереди.
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            [VKAuth refreshAudioToken];
        });
    } else {
        self.drawer = nil;
        [[VKLongPoll shared] stop];

        VKLoginViewController *login = [[VKLoginViewController alloc] init];
        UINavigationController *navigation =
            [[VKNavigationController alloc] initWithRootViewController:login];
        [VKTheme applyToNavigationBar:navigation.navigationBar];

        self.window.rootViewController = navigation;
    }
}

/**
 * Оформление сменилось — экраны собираются заново.
 *
 * Перекрашивать готовые на месте незачем: у каждого экрана свои
 * подложки, тени и значки, и обходить их все — верный способ однажды
 * пропустить один. Проще и надёжнее построить заново, как это делает
 * «Ловит» (MAXAppDelegate.m, themeChanged:). Человек при этом остаётся
 * в настройках — там, где нажал переключатель.
 */
- (void)themeChanged {
    [self showAppropriateRoot];

    if (self.drawer != nil) {
        VKMenuViewController *menu = (VKMenuViewController *)self.drawer.menuController;
        if ([menu respondsToSelector:@selector(openSection:)]) [menu openSection:VKSectionAbout];
    }
}

/// Вход состоялся или слетел. Переключение всегда идёт через смену корневого
/// контроллера целиком: оставлять открытым экран, которому больше нечего
/// показывать, нельзя — он тут же попросит данные и получит отказ.
- (void)sessionChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self showAppropriateRoot];
    });
}

#pragma mark - Жизненный цикл

- (void)applicationDidEnterBackground:(UIApplication *)application {
    // LongPoll держит открытое соединение и ждёт на нём до двадцати пяти
    // секунд. В фоне это соединение всё равно оборвёт система, а попытка
    // читать из оборванного сокета стоит пробуждения процесса.
    [[VKLongPoll shared] stop];
}

- (void)applicationWillEnterForeground:(UIApplication *)application {
    if (![[VKSession current] isAuthorized]) return;

    [[VKLongPoll shared] start];

    // Если при запуске обменный токен добыть не вышло (не было сети),
    // пробуем снова — но только пока его нет.
    [VKAuth ensureExchangeToken];
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    // Пока приложение спало, система закрыла наши сокеты — в том числе
    // слушателя раздачи. Без него музыка и видео открываться не будут.
    [[VKStreamServer shared] restartIfNeeded];
}

- (void)applicationWillTerminate:(UIApplication *)application {
    [[VKLongPoll shared] stop];
}

#pragma mark - Кнопки гарнитуры и системной шторки

- (BOOL)canBecomeFirstResponder { return YES; }

/**
 * События удалённого управления приходят сюда.
 *
 * До iOS 7.1 другого способа нет: MPRemoteCommandCenter появился только
 * в ней, а на «пятёрке» система присылает нажатия кнопок гарнитуры и шторки
 * первому, кто в цепочке ответчиков их обработает. Делегат приложения —
 * последний в этой цепочке и потому самое надёжное место: экран, на котором
 * стоял человек, к этому времени может быть уже закрыт.
 */
- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
    if (event.type != UIEventTypeRemoteControl) return;

    // Пока идёт видеозапись, кнопки управляют ею: человек нажимает
    // на запертом экране ту кнопку, которую на нём и видит.
    if ([VKVideoPlayer isActive]) {
        switch (event.subtype) {
            case UIEventSubtypeRemoteControlTogglePlayPause:
            case UIEventSubtypeRemoteControlPlay:
            case UIEventSubtypeRemoteControlPause:
                [VKVideoPlayer togglePause];
                return;

            case UIEventSubtypeRemoteControlStop:
                [VKVideoPlayer stop];
                return;

            default:
                return;
        }
    }

    VKAudioPlayer *player = [VKAudioPlayer shared];

    switch (event.subtype) {
        case UIEventSubtypeRemoteControlTogglePlayPause:
        case UIEventSubtypeRemoteControlPlay:
        case UIEventSubtypeRemoteControlPause:
            [player togglePause];
            break;

        case UIEventSubtypeRemoteControlNextTrack:
            [player next];
            break;

        case UIEventSubtypeRemoteControlPreviousTrack:
            [player previous];
            break;

        case UIEventSubtypeRemoteControlStop:
            [player stop];
            break;

        default:
            break;
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
