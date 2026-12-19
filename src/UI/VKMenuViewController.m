//
//  VKMenuViewController.m
//

#import "VKMenuViewController.h"
#import "VKDrawerController.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKSession.h"
#import "VKUser.h"
#import "VKImageLoader.h"
#import "VKLongPoll.h"
#import "VKAudioPlayer.h"
#import "VKMiniPlayerView.h"
#import "VKPlayerViewController.h"

#import "VKNewsViewController.h"
#import "VKNotificationsViewController.h"
#import "VKConversationsViewController.h"
#import "VKFriendsViewController.h"
#import "VKGroupsViewController.h"
#import "VKPhotosViewController.h"
#import "VKVideoViewController.h"
#import "VKAudioViewController.h"
#import "VKDocumentsViewController.h"
#import "VKAboutViewController.h"
#import "VKProfileViewController.h"

static const CGFloat VKMenuHeaderHeight = 150.0;
static const CGFloat VKMenuRowHeight = 48.0;

/// В духе iOS 6 строки ниже — 44 точки, как у меню ВКонтакте тех лет:
/// с ровными строками в 48 меню выглядело разреженным.
static CGFloat VKMenuRow(void) {
    return [VKTheme skeuomorphic] ? 44.0 : VKMenuRowHeight;
}

@interface VKMenuViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation VKMenuViewController {
    UITableView *_table;
    UIView *_header;
    UIImageView *_avatar;
    UILabel *_nameLabel;
    UILabel *_statusLabel;

    NSArray *_titles;
    NSArray *_icons;

    NSMutableDictionary *_counters;   // раздел → число
    VKSection _selected;

    VKMiniPlayerView *_mini;
}

#pragma mark - Разделы

+ (UIViewController *)controllerForSection:(VKSection)section {
    switch (section) {
        case VKSectionNews:      return [[VKNewsViewController alloc] init];
        case VKSectionAnswers:   return [[VKNotificationsViewController alloc] init];
        case VKSectionMessages:  return [[VKConversationsViewController alloc] init];
        case VKSectionFriends:   return [[VKFriendsViewController alloc] init];
        case VKSectionGroups:    return [[VKGroupsViewController alloc] init];
        case VKSectionPhotos:
            return [[VKPhotosViewController alloc] initWithOwnerId:[VKSession current].userId];
        case VKSectionVideo:
            return [[VKVideoViewController alloc] initWithOwnerId:[VKSession current].userId];
        case VKSectionAudio:
            return [[VKAudioViewController alloc] initWithOwnerId:[VKSession current].userId];
        case VKSectionDocuments: return [[VKDocumentsViewController alloc] init];
        case VKSectionAbout:     return [[VKAboutViewController alloc] init];
    }
    return [[VKNewsViewController alloc] init];
}

#pragma mark - Жизненный цикл

- (void)viewDidLoad {
    [super viewDidLoad];

    _selected = VKSectionNews;
    _counters = [NSMutableDictionary dictionary];

    _titles = [NSArray arrayWithObjects:@"Новости", @"Ответы", @"Сообщения", @"Друзья",
               @"Группы", @"Фотографии", @"Видео", @"Музыка", @"Документы",
               @"О приложении", nil];

    _icons = [NSArray arrayWithObjects:@"news", @"bell", @"envelope", @"person",
              @"people", @"camera", @"film", @"note", @"doc", @"gear", nil];

    // В духе iOS 6 меню тёмное, иначе белое. Цвет — в одном месте:
    // им же красится таблица, иначе под последней строкой светлел бы край.
    UIColor *background = [VKTheme skeuomorphic] ? [VKTheme menuBackground]
                                                 : [UIColor whiteColor];

    self.view.backgroundColor = background;

    [self buildHeader];

    _table = [[UITableView alloc] initWithFrame:
              CGRectMake(0, VKMenuHeaderHeight, self.view.bounds.size.width,
                         self.view.bounds.size.height - VKMenuHeaderHeight)
                                          style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleHeight | UIViewAutoresizingFlexibleWidth;
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = VKMenuRow();
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.backgroundColor = background;

    [self.view addSubview:_table];

    // Управление плеером живёт и в меню: музыка играет, пока человек читает
    // новости, и ради паузы возвращаться в «Музыку» незачем.
    _mini = [[VKMiniPlayerView alloc] initWithFrame:CGRectZero];

    __weak VKMenuViewController *weakSelf = self;

    _mini.onOpen = ^{
        VKMenuViewController *screen = weakSelf;
        if (screen == nil) return;

        [screen.drawer showSection:[[VKPlayerViewController alloc] init]];
    };

    [self.view addSubview:_mini];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshCounters)
                                                 name:VKLongPollCountersNotification
                                               object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playerChanged)
                                                 name:VKAudioPlayerChangedNotification
                                               object:nil];

    [self loadProfile];
    [self refreshCounters];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)playerChanged {
    [self.view setNeedsLayout];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    CGFloat bar = _mini.hidden ? 0.0 : [VKMiniPlayerView height];

    _mini.frame = CGRectMake(0, height - bar, width, [VKMiniPlayerView height]);

    // Список разделов уступает полосе плеера место, а не прячется под ней.
    _table.frame = CGRectMake(0, VKMenuHeaderHeight, width,
                              height - VKMenuHeaderHeight - bar);

    [self layoutHeader];
}

/**
 * Раскладка шапки — по нынешней ширине, а не по той, что была при сборке.
 *
 * Шторка уже экрана (264 точки из 320), но ширину свою получает от
 * VKDrawerController уже после того, как этот экран собран: обращение
 * к `.view` там и вызывает наш viewDidLoad. Подписи, посчитанные тогда
 * по `bounds`, выходили шириной во весь экран — и статус упирался
 * в край шторки, уползая под содержимое.
 */
- (void)layoutHeader {
    CGFloat width = self.view.bounds.size.width;
    CGFloat top = [self headerTop];

    _header.frame = CGRectMake(0, 0, width, VKMenuHeaderHeight);
    _avatar.frame = CGRectMake(16, top, 64, 64);

    _nameLabel.frame = CGRectMake(16, top + 74, width - 32, 22);
    _statusLabel.frame = CGRectMake(16, top + 96, width - 32, 18);
}

/// Полоса состояния налезает на шапку на iOS 7+ — отсюда и отступ сверху.
- (CGFloat)headerTop {
    return [[UIDevice currentDevice].systemVersion floatValue] >= 7.0 ? 28.0 : 16.0;
}

#pragma mark - Шапка

- (void)buildHeader {
    // Все рамки здесь считает layoutHeader: ширина шторки на этот час
    // ещё не известна.
    UIView *header = [[UIView alloc] initWithFrame:CGRectZero];
    header.backgroundColor = [VKTheme headerBackground];

    _header = header;

    // В духе iOS 6 шапка не ровная, а с градиентом того же цвета.
    if ([VKTheme skeuomorphic]) {
        UIImageView *shade = [[UIImageView alloc] initWithImage:
            [VKTheme gradientFrom:[VKTheme color:[VKTheme headerBackground] shiftedBy:0.05]
                               to:[VKTheme headerBottom]
                           height:VKMenuHeaderHeight
                             edge:[VKTheme color:[VKTheme headerBottom] shiftedBy:-0.12]
                         atBottom:YES]];
        shade.frame = CGRectMake(0, 0, 320.0, VKMenuHeaderHeight);
        shade.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [header addSubview:shade];
    }

    _avatar = [[UIImageView alloc] initWithFrame:CGRectZero];
    _avatar.image = [VKTheme avatarPlaceholder];
    _avatar.contentMode = UIViewContentModeScaleAspectFill;
    _avatar.clipsToBounds = YES;
    _avatar.layer.cornerRadius = 32.0;
    [header addSubview:_avatar];

    _nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _nameLabel.backgroundColor = [UIColor clearColor];
    _nameLabel.textColor = [UIColor whiteColor];
    _nameLabel.font = [UIFont boldSystemFontOfSize:17.0];
    _nameLabel.text = [VKSession current].userName;
    [VKTheme embossLabel:_nameLabel onDark:YES];
    [header addSubview:_nameLabel];

    _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _statusLabel.backgroundColor = [UIColor clearColor];
    _statusLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.75];
    _statusLabel.font = [VKTheme smallFont];
    [VKTheme embossLabel:_statusLabel onDark:YES];

    // Статус бывает длиной в предложение, а место под него — одна строка
    // в шапке. Без этого он обрезался ровно по краю, посреди слова,
    // и выглядел как ошибка отрисовки.
    _statusLabel.numberOfLines = 1;
    _statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [header addSubview:_statusLabel];

    // По шапке — переход на свою страницу, как в приложении для Android.
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(openMyPage)];
    [header addGestureRecognizer:tap];
    header.userInteractionEnabled = YES;

    [self layoutHeader];

    [self.view addSubview:header];

    NSString *photo = [VKSession current].userPhoto;
    if (photo.length > 0) {
        [VKImageLoader loadURL:photo intoImage:_avatar placeholder:[VKTheme avatarPlaceholder]];
    }
}

- (void)openMyPage {
    VKProfileViewController *profile = [[VKProfileViewController alloc]
                                        initWithUserId:[VKSession current].userId];
    [self.drawer showSection:profile];
}

#pragma mark - Данные

/// Имя и аватарка нужны только для шапки, поэтому запрашиваются один раз
/// за запуск и запоминаются в настройках: до ответа сервера показывается
/// прошлое значение, и шапка не мигает пустотой.
- (void)loadProfile {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:@"photo_200,status,online" forKey:@"fields"];

    [[VKApi shared] call:@"users.get" params:params completion:^(id response, NSError *error) {
        NSDictionary *json = VKJsonDictionaryAt(response, 0);
        if (json == nil) return;

        VKUser *user = [VKUser userFromJson:json];

        [VKSession current].userName = [user displayName];
        [VKSession current].userPhoto = user.photoBig;

        _nameLabel.text = [user displayName];
        _statusLabel.text = user.status;

        [VKImageLoader loadURL:user.photoBig
                     intoImage:_avatar
                   placeholder:[VKTheme avatarPlaceholder]];
    }];
}

- (void)refreshCounters {
    [[VKApi shared] call:@"account.getCounters" params:nil completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) return;

        [_counters removeAllObjects];

        NSInteger messages = VKJsonInteger(response, @"messages");
        NSInteger friends = VKJsonInteger(response, @"friends");
        NSInteger notifications = VKJsonInteger(response, @"notifications");

        if (messages > 0) {
            [_counters setObject:[NSNumber numberWithInteger:messages]
                          forKey:[NSNumber numberWithInteger:VKSectionMessages]];
        }
        if (friends > 0) {
            [_counters setObject:[NSNumber numberWithInteger:friends]
                          forKey:[NSNumber numberWithInteger:VKSectionFriends]];
        }
        if (notifications > 0) {
            [_counters setObject:[NSNumber numberWithInteger:notifications]
                          forKey:[NSNumber numberWithInteger:VKSectionAnswers]];
        }

        [_table reloadData];
    }];
}

#pragma mark - Таблица

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_titles.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"menu";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
        cell.selectionStyle = UITableViewCellSelectionStyleGray;
    }

    BOOL current = (indexPath.row == _selected);
    BOOL skeuomorphic = [VKTheme skeuomorphic];

    cell.textLabel.text = [_titles objectAtIndex:indexPath.row];
    cell.textLabel.font = [UIFont systemFontOfSize:16.0];
    cell.textLabel.backgroundColor = [UIColor clearColor];

    if (skeuomorphic) {
        // Тёмная строка с тиснёными разделителями, выделенная — синяя.
        // Подложка картинкой, а не цветом: иначе на iOS 7 ячейка залила бы
        // её белым поверх (фон ячейки там рисуется поверх backgroundView).
        cell.backgroundColor = [VKTheme menuBackground];

        UIImageView *row = [[UIImageView alloc] initWithImage:
                            [VKTheme menuRowSelected:current height:VKMenuRow()]];
        cell.backgroundView = row;
        cell.selectedBackgroundView = [[UIImageView alloc] initWithImage:
                                       [VKTheme menuRowSelected:YES height:VKMenuRow()]];

        cell.textLabel.textColor = current ? [UIColor whiteColor] : [VKTheme menuText];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16.0];
        [VKTheme embossLabel:cell.textLabel onDark:YES];

        cell.imageView.image = [VKTheme embossedIconNamed:[_icons objectAtIndex:indexPath.row]
                                                     size:22.0
                                                    color:current ? [UIColor whiteColor]
                                                                  : [UIColor colorWithWhite:0.72
                                                                                      alpha:1.0]];
    } else {
        cell.backgroundView = nil;
        cell.selectedBackgroundView = nil;
        cell.textLabel.shadowColor = nil;

        cell.textLabel.textColor = current ? [VKTheme blue] : [VKTheme primaryText];
        cell.backgroundColor = current ? [VKTheme lightBlue] : [UIColor whiteColor];

        cell.imageView.image = [VKIcons iconNamed:[_icons objectAtIndex:indexPath.row]
                                              size:24.0
                                             color:current ? [VKTheme blue] : [VKTheme secondaryText]];
    }

    // Счётчик справа — синяя плашка с числом, как в приложении для Android.
    NSNumber *counter = [_counters objectForKey:[NSNumber numberWithInteger:indexPath.row]];

    if (counter != nil) {
        UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 34, 22)];
        badge.text = [counter stringValue];
        badge.font = [UIFont boldSystemFontOfSize:13.0];
        badge.textAlignment = NSTextAlignmentCenter;

        if (skeuomorphic) {
            // Выпуклая плашка, как счётчики iOS 6: подложкой — капсула,
            // надпись белая с вдавленной тенью.
            UIImageView *pill = [[UIImageView alloc] initWithImage:[VKTheme badgeCapsule]];
            pill.frame = CGRectMake(0, 0, 34, 20);

            badge.frame = pill.bounds;
            badge.backgroundColor = [UIColor clearColor];
            badge.textColor = [UIColor whiteColor];
            [VKTheme embossLabel:badge onDark:YES];
            [pill addSubview:badge];

            cell.accessoryView = pill;
        } else {
            badge.textColor = [VKTheme blue];
            badge.backgroundColor = [VKTheme lightBlue];
            badge.layer.cornerRadius = 4.0;
            badge.clipsToBounds = YES;

            cell.accessoryView = badge;
        }
    } else {
        cell.accessoryView = nil;
    }

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    [self openSection:(VKSection)indexPath.row];
}

- (void)openSection:(VKSection)section {
    _selected = section;
    [_table reloadData];

    [self.drawer showSection:[[self class] controllerForSection:_selected]];
}

@end
