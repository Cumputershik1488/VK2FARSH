//
//  VKAboutViewController.m
//

#import "VKAboutViewController.h"
#import "VKTheme.h"
#import "VKTls.h"
#import "VKSettings.h"
#import "VKSession.h"
#import "VKKeychain.h"
#import "VKImageLoader.h"
#import "VKMediaCache.h"
#import "VKFormat.h"
#import "VKLog.h"
#import "VKIcons.h"
#import "VKAppDelegate.h"
#import "VKDrawerController.h"
#import "VKGroupedCell.h"

typedef NS_ENUM(NSInteger, VKAboutSection) {
    VKAboutSectionApplication = 0,
    VKAboutSectionAuthor,
    VKAboutSectionSettings,
    VKAboutSectionProxy,
    VKAboutSectionLog,
    VKAboutSectionStorage,
    VKAboutSectionAccount,
    VKAboutSectionCount
};

/**
 * Отладочное показывается только в отладочной сборке.
 *
 * Это прокси, «Принимать любые сертификаты» и журнал. Дело не
 * в секретности — все трое в обычной работе способны всё сломать
 * и ничего не объяснить:
 *
 *   адрес прокси остаётся в настройках, Charles на том конце давно
 *   выключен, и приложение молча перестаёт ходить в сеть;
 *
 *   принятый чужой сертификат — это дыра ровно в том месте, ради
 *   которого писался свой TLS;
 *
 *   журнал пишет в файл имена собеседников и адреса вложений, и растёт
 *   он незаметно.
 *
 * В отладочной сборке всё это к месту и риск понятен. В обычной —
 * нет, и нечего этому там стоять.
 */
#ifdef VK2U_DEBUG
static const BOOL VKAboutShowsDebug = YES;
#else
static const BOOL VKAboutShowsDebug = NO;
#endif

/**
 * Строки раздела «Настройки» — по смыслу, а не по номеру.
 *
 * Номер у них разный в разных сборках: «Принимать любые сертификаты»
 * есть только в отладочной, и всё, что ниже, сдвигается. Раскладывать
 * это по числам значит однажды переключить не тот тумблер.
 */
typedef NS_ENUM(NSInteger, VKAboutSetting) {
    VKAboutSettingImages = 0,
    VKAboutSettingMarkAsRead,
    VKAboutSettingCommunities,
    VKAboutSettingQuality,
    VKAboutSettingSkeuomorphic,
    VKAboutSettingInsecureTls,
    VKAboutSettingNone
};

/**
 * Куда ведут строки раздела «Разработчик».
 *
 * Те же, что и в «Трубаче»: приложения разные, а человек за ними один,
 * и искать его в двух местах по-разному незачем.
 */
static NSString *const VKAboutAuthorName = @"Computershik";

static NSString *const VKAboutLinkForum = @"https://4pda.to/forum/index.php?showuser=4458524";
static NSString *const VKAboutLinkTelegram = @"https://t.me/cmplog";
static NSString *const VKAboutLinkDonate = @"https://pay.cloudtips.ru/p/83821e32";

@interface VKAboutViewController () <UITableViewDataSource, UITableViewDelegate,
                                     UIAlertViewDelegate, UIActionSheetDelegate>
@end

@implementation VKAboutViewController {
    UITableView *_table;
    UIAlertView *_signOutAlert;
    UIAlertView *_clearLogAlert;
    UIAlertView *_proxyAlert;
    NSInteger _proxyRow;          // какую строку правим: 0 — адрес, 1 — порт
    UIActionSheet *_qualitySheet;
}

/// Какая настройка стоит в этой строке.
- (VKAboutSetting)settingForRow:(NSInteger)row {
    switch (row) {
        case 0: return VKAboutSettingImages;
        case 1: return VKAboutSettingMarkAsRead;
        case 2: return VKAboutSettingCommunities;
        case 3: return VKAboutSettingQuality;
        case 4: return VKAboutSettingSkeuomorphic;
        case 5: return VKAboutShowsDebug ? VKAboutSettingInsecureTls : VKAboutSettingNone;
    }

    return VKAboutSettingNone;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"О приложении";
    self.view.backgroundColor = [VKTheme pageBackground];

    _table = [[UITableView alloc] initWithFrame:self.view.bounds
                                          style:UITableViewStyleGrouped];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self;
    _table.delegate = self;
    [VKTheme applyToGroupedTable:_table];
    [self.view addSubview:_table];

    [self installBackWayOut];
}

/**
 * Как отсюда уйти.
 *
 * Экран открывается двумя путями: из бокового меню и со страницы входа.
 * Во втором случае он лежит в стопке поверх входа, и навигация сама
 * рисует «назад». В первом он в стопке один — и уйти было нечем: меню
 * вызывалось только протяжкой от края, о которой никто не догадывается.
 */
- (void)installBackWayOut {
    if (self.navigationController.viewControllers.count > 1) return;

    [VKTheme setLeftItem:[VKTheme barButtonWithIcon:@"menu" target:self
                                             action:@selector(toggleMenu)]
                 forItem:self.navigationItem];
}

- (void)toggleMenu {
    [[VKAppDelegate shared].drawer toggleMenu];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [_table reloadData];
}

#pragma mark - Таблица

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    // Раздел «Аккаунт» показывается только вошедшим: экран открывается
    // и до входа — из окна с QR-кодом.
    NSInteger count = [[VKSession current] isAuthorized]
        ? VKAboutSectionCount : VKAboutSectionCount - 1;

    return count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case VKAboutSectionApplication: return 4;
        case VKAboutSectionAuthor:      return 4;
        case VKAboutSectionSettings:    return VKAboutShowsDebug ? 6 : 5;
        case VKAboutSectionProxy:       return VKAboutShowsDebug ? 2 : 0;
        case VKAboutSectionLog:         return VKAboutShowsDebug ? 3 : 0;
        case VKAboutSectionStorage:     return 2;
        case VKAboutSectionAccount:     return 1;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case VKAboutSectionApplication: return @"Приложение";
        case VKAboutSectionAuthor:      return @"Разработчик";
        case VKAboutSectionSettings:    return @"Настройки";
        case VKAboutSectionProxy:       return VKAboutShowsDebug ? @"Отладка" : nil;
        case VKAboutSectionLog:         return VKAboutShowsDebug ? @"Журнал" : nil;
        case VKAboutSectionStorage:     return @"Хранилище";
        case VKAboutSectionAccount:     return @"Аккаунт";
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == VKAboutSectionAuthor) {
        return @"Неофициальный клиент ВКонтакте, написанный ради старых "
                "устройств. Товарные знаки принадлежат их правообладателям.";
    }

    if (section == VKAboutSectionSettings) {
        NSString *quality =
            @"С выбранного качества начинается показ любой записи; "
             "поменять его можно и прямо у проигрывателя — кнопкой рядом "
             "с перемоткой, и выбранное там запомнится здесь. Если такого "
             "качества у записи нет, возьмётся ближайшее меньшее.";

        if (!VKAboutShowsDebug) return quality;

        return [quality stringByAppendingString:
                @"\n\n«Принимать любые сертификаты» нужно только для того, "
                 "чтобы посмотреть свой же трафик в Charles. В обычной "
                 "работе — выключено."];
    }

    if (section == VKAboutSectionProxy && VKAboutShowsDebug) {
        return @"Весь трафик пойдёт через этот прокси — это Charles "
                "на компьютере. Свой сокет мимо системы значит и то, что "
                "настройки Wi-Fi на приложение не действуют.\n\nЧтобы Charles "
                "увидел содержимое, включите «Принимать любые сертификаты»: "
                "он подменяет сертификат сервера своим. Пустой адрес — прокси "
                "выключен.";
    }

    if (section == VKAboutSectionLog && VKAboutShowsDebug) {
        // Путь показывается целиком: забирать файл всё равно придётся
        // из папки приложения, и знать, что искать, надо заранее.
        return [NSString stringWithFormat:
                @"Файл лежит в папке приложения и забирается через iTunes "
                 "или «Файлы» → «На iPhone» → VK2U.\n\n%@\n\nЧерез журнал "
                 "проходят имена собеседников и адреса вложений — если "
                 "собираетесь его кому-то отправить, посмотрите, что в нём.",
                VKLogPath()];
    }

    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"about";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKGroupedCell alloc] initWithStyle:UITableViewCellStyleValue1
                                    reuseIdentifier:identifier];
    }

    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.textColor = [VKTheme primaryText];
    cell.detailTextLabel.text = nil;
    cell.textLabel.font = [UIFont systemFontOfSize:15.0];
    cell.textLabel.numberOfLines = 1;

    switch (indexPath.section) {
        case VKAboutSectionApplication:
            [self fillApplicationRow:indexPath.row into:cell];
            break;

        case VKAboutSectionAuthor:
            [self fillAuthorRow:indexPath.row into:cell];
            break;

        case VKAboutSectionSettings:
            [self fillSettingsRow:indexPath.row into:cell];
            break;

        case VKAboutSectionProxy:
            cell.textLabel.text = (indexPath.row == 0) ? @"Адрес прокси" : @"Порт";
            cell.textLabel.font = [UIFont systemFontOfSize:14.0];
            cell.detailTextLabel.text = (indexPath.row == 0)
                ? ([VKSettings proxyHost].length > 0 ? [VKSettings proxyHost] : @"выключен")
                : [NSString stringWithFormat:@"%ld", (long)[VKSettings proxyPort]];
            cell.selectionStyle = UITableViewCellSelectionStyleBlue;
            break;

        case VKAboutSectionLog:
            [self fillLogRow:indexPath.row into:cell];
            break;

        case VKAboutSectionStorage:
            if (indexPath.row == 0) {
                cell.textLabel.text = @"Очистить кэш картинок";
                cell.detailTextLabel.text = VKFormatBytes([VKImageLoader diskCacheSize]);
            } else {
                cell.textLabel.text = @"Очистить кэш музыки и видео";
                cell.detailTextLabel.text = VKFormatBytes([self mediaCacheSize]);
            }
            cell.selectionStyle = UITableViewCellSelectionStyleBlue;
            break;

        case VKAboutSectionAccount:
            cell.textLabel.text = @"Выйти из аккаунта";
            cell.textLabel.textColor = [UIColor colorWithRed:0.8 green:0.15 blue:0.15 alpha:1.0];
            cell.selectionStyle = UITableViewCellSelectionStyleBlue;
            break;
    }

    [VKTheme applyToGroupedCell:cell indexPath:indexPath table:tableView];

    return cell;
}

- (void)fillApplicationRow:(NSInteger)row into:(UITableViewCell *)cell {
    NSBundle *bundle = [NSBundle mainBundle];

    switch (row) {
        case 0:
            cell.textLabel.text = @"Версия";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ (%@)%@",
                [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"],
                [bundle objectForInfoDictionaryKey:@"CFBundleVersion"],
                VKAboutShowsDebug ? @" — отладочная" : @""];
            break;

        case 1:
            cell.textLabel.text = @"Система";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"iOS %@",
                                         [UIDevice currentDevice].systemVersion];
            break;

        case 2:
            // Не украшение: если корней не загрузилось, ни один запрос
            // не пройдёт, и увидеть это надо здесь, а не в журнале.
            cell.textLabel.text = @"Криптография";
            cell.detailTextLabel.text = [VKTls libraryDescription];
            cell.textLabel.font = [UIFont systemFontOfSize:14.0];
            break;

        case 3:
            cell.textLabel.text = @"Токен";
            cell.detailTextLabel.text = [VKKeychain usingFallbackStorage]
                ? @"в настройках" : @"в связке ключей";
            break;
    }
}

/// Адрес, на который ведёт строка. Пусто — строка не ссылка.
- (NSString *)authorLinkForRow:(NSInteger)row {
    switch (row) {
        case 1: return VKAboutLinkForum;
        case 2: return VKAboutLinkTelegram;
        case 3: return VKAboutLinkDonate;
    }

    return nil;
}

- (void)fillAuthorRow:(NSInteger)row into:(UITableViewCell *)cell {
    cell.textLabel.font = [UIFont systemFontOfSize:15.0];

    if (row == 0) {
        cell.textLabel.text = @"Автор";
        cell.detailTextLabel.text = VKAboutAuthorName;
        return;
    }

    switch (row) {
        case 1: cell.textLabel.text = @"Страница на 4PDA"; break;
        case 2: cell.textLabel.text = @"Telegram-канал"; break;
        case 3: cell.textLabel.text = @"Поддержать финансово"; break;
    }

    // Ссылки синие и нажимаются: открываются они в браузере, и выглядеть
    // должны тем, чем являются.
    cell.textLabel.textColor = [VKTheme linkText];
    cell.selectionStyle = UITableViewCellSelectionStyleBlue;
}

- (void)fillSettingsRow:(NSInteger)row into:(UITableViewCell *)cell {
    VKAboutSetting setting = [self settingForRow:row];

    // Качество — не переключатель: качеств шесть с лишним, и выбор
    // из них показывается листком.
    if (setting == VKAboutSettingQuality) {
        cell.textLabel.text = @"Качество видео";
        cell.textLabel.font = [UIFont systemFontOfSize:14.0];
        cell.detailTextLabel.text = [VKSettings nameForVideoQuality:[VKSettings videoQuality]];
        cell.selectionStyle = UITableViewCellSelectionStyleBlue;
        return;
    }

    NSString *title = @"";
    BOOL value = NO;

    switch (setting) {
        case VKAboutSettingImages:      title = @"Загружать картинки";   value = [VKSettings loadImagesAutomatically]; break;
        case VKAboutSettingMarkAsRead:  title = @"Отмечать прочитанным"; value = [VKSettings markAsRead]; break;
        case VKAboutSettingCommunities: title = @"Показывать сообщества"; value = [VKSettings showCommunityChats]; break;
        case VKAboutSettingSkeuomorphic: title = @"Оформление в стиле iOS 6"; value = [VKTheme skeuomorphic]; break;
        case VKAboutSettingInsecureTls: title = @"Принимать любые сертификаты"; value = [VKSettings insecureTlsAllowed]; break;
        default: break;
    }

    cell.textLabel.text = title;
    cell.textLabel.font = [UIFont systemFontOfSize:14.0];

    UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
    toggle.on = value;
    toggle.tag = setting;
    [toggle addTarget:self action:@selector(toggleChanged:)
     forControlEvents:UIControlEventValueChanged];

    cell.accessoryView = toggle;
}

- (void)fillLogRow:(NSInteger)row into:(UITableViewCell *)cell {
    cell.textLabel.font = [UIFont systemFontOfSize:14.0];

    switch (row) {
        case 0: {
            cell.textLabel.text = @"Писать журнал в файл";

            UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
            toggle.on = VKLogToFileEnabled();
            [toggle addTarget:self action:@selector(logToggleChanged:)
             forControlEvents:UIControlEventValueChanged];

            cell.accessoryView = toggle;
            break;
        }

        case 1:
            cell.textLabel.text = @"Размер";
            cell.detailTextLabel.text = VKLogSize() > 0
                ? VKFormatBytes(VKLogSize()) : @"пусто";
            break;

        case 2:
            cell.textLabel.text = @"Стереть журнал";
            cell.textLabel.textColor = [UIColor colorWithRed:0.8 green:0.15 blue:0.15 alpha:1.0];
            cell.selectionStyle = UITableViewCellSelectionStyleBlue;
            break;
    }
}

- (void)logToggleChanged:(UISwitch *)toggle {
    VKLogSetToFileEnabled(toggle.on);

    // Первая же запись после включения объясняет в самом файле, откуда он
    // взялся: журнал часто читают без всякого представления о приложении.
    NSLog(@"[VK2U] запись журнала %@ вручную", toggle.on ? @"включена" : @"выключена");

    [_table reloadData];
}

/// Сколько занимает скачанное. Считает сам склад: он же знает,
/// из каких папок состоит (см. VKMediaCache.h).
- (unsigned long long)mediaCacheSize {
    return [VKMediaCache size];
}

- (void)clearMediaCache {
    [VKMediaCache clear];
    NSLog(@"[VK2U] скачанное стёрто");
}

- (void)toggleChanged:(UISwitch *)toggle {
    switch (toggle.tag) {
        case VKAboutSettingImages:
            [VKSettings setLoadImagesAutomatically:toggle.on];
            break;

        case VKAboutSettingMarkAsRead:
            [VKSettings setMarkAsRead:toggle.on];
            break;

        case VKAboutSettingCommunities:
            [VKSettings setShowCommunityChats:toggle.on];
            break;

        case VKAboutSettingSkeuomorphic: {
            // Смена оформления пересобирает все экраны, этот тоже. Делать
            // это прямо в обработчике тумблера нельзя: он ещё не доехал,
            // а его экран уже выброшен. Даём ему доехать.
            BOOL on = toggle.on;

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [VKTheme setSkeuomorphic:on];
            });
            break;
        }

        case VKAboutSettingInsecureTls:
            [VKSettings setInsecureTlsAllowed:toggle.on];

            // Уже согласованные сессии забываем: они договаривались
            // по прежним правилам проверки.
            [VKTls forgetSessions];
            break;

        default:
            break;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (indexPath.section == VKAboutSectionAuthor) {
        NSString *address = [self authorLinkForRow:indexPath.row];
        if (address.length == 0) return;

        NSURL *url = [NSURL URLWithString:address];
        if (url != nil) [[UIApplication sharedApplication] openURL:url];

        return;
    }

    if (indexPath.section == VKAboutSectionProxy && VKAboutShowsDebug) {
        _proxyRow = indexPath.row;

        // Поле ввода в UIAlertView появилось в iOS 5 — как раз наша нижняя
        // граница. Своего окна с полем ради двух строк заводить незачем.
        _proxyAlert = [[UIAlertView alloc]
                       initWithTitle:(indexPath.row == 0 ? @"Адрес прокси" : @"Порт прокси")
                             message:(indexPath.row == 0
                                      ? @"Например, 192.168.1.10 — адрес компьютера "
                                         "с Charles в той же сети Wi-Fi"
                                      : @"У Charles по умолчанию 8888")
                            delegate:self
                   cancelButtonTitle:@"Отмена"
                   otherButtonTitles:@"Сохранить", nil];

        _proxyAlert.alertViewStyle = UIAlertViewStylePlainTextInput;

        UITextField *field = [_proxyAlert textFieldAtIndex:0];
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;

        if (indexPath.row == 0) {
            field.placeholder = @"192.168.1.10";
            field.text = [VKSettings proxyHost];
        } else {
            field.keyboardType = UIKeyboardTypeNumberPad;
            field.text = [NSString stringWithFormat:@"%ld", (long)[VKSettings proxyPort]];
        }

        [_proxyAlert show];
        return;
    }

    if (indexPath.section == VKAboutSectionSettings
        && [self settingForRow:indexPath.row] == VKAboutSettingQuality) {
        _qualitySheet = [[UIActionSheet alloc] initWithTitle:@"Качество видео"
                                                    delegate:self
                                           cancelButtonTitle:nil
                                      destructiveButtonTitle:nil
                                           otherButtonTitles:nil];

        NSArray *qualities = [VKSettings videoQualities];
        NSInteger chosen = [VKSettings videoQuality];

        for (NSUInteger i = 0; i < qualities.count; i++) {
            NSInteger quality = [[qualities objectAtIndex:i] integerValue];

            NSString *name = [VKSettings nameForVideoQuality:quality];
            if (quality == chosen) name = [name stringByAppendingString:@" ✓"];

            [_qualitySheet addButtonWithTitle:name];
        }

        _qualitySheet.cancelButtonIndex = [_qualitySheet addButtonWithTitle:@"Отмена"];
        [_qualitySheet showInView:self.view];
        return;
    }

    if (indexPath.section == VKAboutSectionLog && VKAboutShowsDebug && indexPath.row == 2) {
        _clearLogAlert = [[UIAlertView alloc] initWithTitle:@"Стереть журнал?"
                                                    message:nil
                                                   delegate:self
                                          cancelButtonTitle:@"Отмена"
                                          otherButtonTitles:@"Стереть", nil];
        [_clearLogAlert show];
        return;
    }

    if (indexPath.section == VKAboutSectionStorage) {
        if (indexPath.row == 0) {
            [VKImageLoader clearCache];
        } else {
            [self clearMediaCache];
        }

        [tableView reloadData];
        return;
    }

    if (indexPath.section == VKAboutSectionAccount) {
        _signOutAlert = [[UIAlertView alloc] initWithTitle:@"Выйти из аккаунта?"
                                                   message:@"Токен будет забыт, "
                                                            "и войти придётся заново по QR-коду."
                                                  delegate:self
                                         cancelButtonTitle:@"Отмена"
                                         otherButtonTitles:@"Выйти", nil];
        [_signOutAlert show];
    }
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (sheet != _qualitySheet || index == sheet.cancelButtonIndex) return;

    NSArray *qualities = [VKSettings videoQualities];
    if ((NSUInteger)index >= qualities.count) return;

    [VKSettings setVideoQuality:[[qualities objectAtIndex:(NSUInteger)index] integerValue]];
    [_table reloadData];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)index {
    if (alertView == _signOutAlert) {
        if (index == 1) [[VKSession current] signOut];
        return;
    }

    if (alertView == _clearLogAlert) {
        if (index == 1) VKLogClear();
        [_table reloadData];
        return;
    }

    if (alertView == _proxyAlert) {
        if (index == 1) {
            NSString *value = [[alertView textFieldAtIndex:0] text];

            if (_proxyRow == 0) {
                [VKSettings setProxyHost:value];
                NSLog(@"[VK2U] прокси: %@", value.length > 0 ? value : @"выключен");
            } else {
                [VKSettings setProxyPort:[value integerValue]];
                NSLog(@"[VK2U] порт прокси: %ld", (long)[value integerValue]);
            }
        }

        [_table reloadData];
        return;
    }

    [_table reloadData];
}

@end
