//
//  VKProfileViewController.m
//

#import "VKProfileViewController.h"
#import "VKPostCell.h"
#import "VKPost.h"
#import "VKUser.h"
#import "VKAttachment.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKFormat.h"
#import "VKImageLoader.h"
#import "VKSession.h"
#import "VKChatViewController.h"
#import "VKPhotosViewController.h"
#import "VKPhotoViewerController.h"
#import "VKVideoPlayer.h"
#import "VKAttachmentOpener.h"
#import "VKCountersView.h"
#import "VKPhotoStripView.h"
#import "VKTabStrip.h"
#import "VKVideoViewController.h"
#import "VKAudioViewController.h"
#import "VKFriendsViewController.h"
#import "VKGroupsViewController.h"
#import "VKAudioPlayer.h"
#import "VKLinkRouter.h"
#import "VKPostPageViewController.h"

static const CGFloat VKProfileAvatar = 80.0;
static const CGFloat VKProfileHeaderBase = 210.0;

@implementation VKProfileViewController {
    long long _userId;
    VKUser *_user;

    UIView *_header;
    UIImageView *_avatar;
    UILabel *_name;
    UILabel *_presence;
    UILabel *_city;
    UIButton *_messageButton;
    UIButton *_actionButton;
    VKCountersView *_counters;
    VKPhotoStripView *_strip;
    VKTabStrip *_tabs;

    NSInteger _tab;             // 0 — все записи, 1 — только свои
    NSInteger _stripAsked;      // сколько снимков уже просили

    BOOL _busy;                 // идёт подписка или дружба — кнопка заперта
    NSMutableSet *_expanded;
}

- (id)initWithUserId:(long long)userId {
    self = [super init];
    if (self) {
        _userId = userId;
        _expanded = [NSMutableSet set];
        self.pageSize = 20;

        // Своя страница открывается из меню — там нужен гамбургер; чужая
        // всегда открыта вглубь, и слева стоит «назад».
        self.showsMenuButton = (userId == [VKSession current].userId);
    }
    return self;
}

/// Строки в духе iOS 6 здесь не общие: стена — те же карточки, что и в ленте.
- (BOOL)usesRowStyle {
    return NO;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Страница";
    self.tableView.backgroundColor = [VKTheme feedBackground];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;

    [self buildHeader];
    [self loadUser];
}

#pragma mark - Шапка

- (void)buildHeader {
    // Шапка тёмно-синяя, как в клиенте ВКонтакте тех лет: имя и плитки
    // счётчиков на синем, а белая стена начинается сразу под ними. Белая
    // шапка на белой стене сливалась в одно полотно, и где кончается
    // страница человека, а где начинаются его записи, было не видно.
    _header = [[UIView alloc] initWithFrame:
               CGRectMake(0, 0, self.view.bounds.size.width, VKProfileHeaderBase)];
    _header.backgroundColor = [VKTheme headerBackground];

    _avatar = [[UIImageView alloc] initWithFrame:CGRectMake(12, 12, VKProfileAvatar, VKProfileAvatar)];
    _avatar.contentMode = UIViewContentModeScaleAspectFill;
    _avatar.clipsToBounds = YES;

    // Аватарка квадратная со скруглением, а не кружком: кружок появился
    // в оформлении ВКонтакте много позже, а на этих экранах он смотрелся
    // бы гостем из другого десятилетия.
    _avatar.layer.cornerRadius = 3.0;

    // Заглушка ставится сразу, до ответа сервера.
    //
    // Раньше здесь был только серый цвет подложки — и пока страница
    // не загрузилась, шапка выглядела пустой: светло-серый круг на белом
    // не виден вовсе, и понять, грузится ли что-нибудь, было нельзя.
    _avatar.image = [VKTheme avatarPlaceholder];
    _avatar.userInteractionEnabled = YES;
    [_header addSubview:_avatar];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(openAvatar)];
    [_avatar addGestureRecognizer:tap];

    _name = [[UILabel alloc] initWithFrame:CGRectZero];
    _name.font = [UIFont boldSystemFontOfSize:20.0];
    _name.textColor = [UIColor whiteColor];
    _name.backgroundColor = [UIColor clearColor];
    _name.numberOfLines = 2;
    [_header addSubview:_name];

    _presence = [[UILabel alloc] initWithFrame:CGRectZero];
    _presence.font = [VKTheme subtitleFont];
    _presence.textColor = [VKTheme headerSecondaryText];
    _presence.backgroundColor = [UIColor clearColor];
    [_header addSubview:_presence];

    _city = [[UILabel alloc] initWithFrame:CGRectZero];
    _city.font = [VKTheme subtitleFont];
    _city.textColor = [UIColor whiteColor];
    _city.backgroundColor = [UIColor clearColor];
    [_header addSubview:_city];

    // Две кнопки в ряд: главное действие (подписаться, добавить в друзья)
    // и сообщение. Главная — синяя, вторая — светлая с синей надписью:
    // так же устроена страница в приложении для Android, и по цвету сразу
    // понятно, что нажимают чаще.
    _actionButton = [self headerButtonWithAction:@selector(mainAction)];
    _messageButton = [self headerButtonWithAction:@selector(openChat)];

    [self paintButton:_actionButton primary:YES];
    [self paintButton:_messageButton primary:NO];

    // До ответа сервера неизвестно ни одно из двух: подписаны ли мы и можно
    // ли писать. Пустые синие прямоугольники в шапке хуже, чем их отсутствие.
    _actionButton.hidden = YES;
    _messageButton.hidden = YES;

    _counters = [[VKCountersView alloc] initWithFrame:CGRectZero];

    __weak VKProfileViewController *weakSelf = self;
    _counters.onTap = ^(NSString *what) { [weakSelf openSection:what]; };

    [_header addSubview:_counters];

    // Ряд последних снимков: по странице человека чаще всего заходят
    // именно за ними.
    _strip = [[VKPhotoStripView alloc] initWithFrame:CGRectZero];
    _strip.onTap = ^(NSInteger index) { [weakSelf openStripAt:index]; };
    [_header addSubview:_strip];

    // Вкладки стены — как в том же клиенте: у себя видно и чужие записи
    // на своей стене, и только свои.
    _tabs = [[VKTabStrip alloc] initWithTitles:
             [NSArray arrayWithObjects:@"Все записи", @"Мои записи", nil]];
    _tabs.onSelect = ^(NSInteger index) { [weakSelf switchToTab:index]; };
    _tabs.hidden = YES;
    [_header addSubview:_tabs];

    self.tableView.tableHeaderView = _header;
}

/// Кнопка шапки: надпись в одну строку и обрезка по краю, иначе длинное
/// «Написать сообщение» на узком экране расползалось на две строки
/// и выходило за синий прямоугольник.
- (UIButton *)headerButtonWithAction:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

    button.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
    button.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    button.titleLabel.textAlignment = NSTextAlignmentCenter;
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 8);
    button.layer.cornerRadius = 4.0;

    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_header addSubview:button];

    return button;
}

/// Обе кнопки на синей шапке светлее её самой, главная — ещё светлее.
/// Белая кнопка здесь читалась бы как «нажми обязательно», а это всего
/// лишь подписка и сообщение.
- (void)paintButton:(UIButton *)button primary:(BOOL)primary {
    button.backgroundColor = primary ? [VKTheme headerButton] : [VKTheme headerTile];

    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button setTitleColor:[VKTheme headerSecondaryText] forState:UIControlStateDisabled];
}

- (void)layoutHeader {
    CGFloat width = self.view.bounds.size.width;

    // Раскладка идёт от ширины вида, а она в первом проходе бывает нулевой.
    // Считать по ней — значит выдать отрицательные ширины подписям
    // и потерять их с экрана до следующего прохода.
    if (width < 100.0) return;

    CGFloat left = 12 + VKProfileAvatar + 12;
    CGFloat inner = width - left - 12;

    _avatar.frame = CGRectMake(12, 12, VKProfileAvatar, VKProfileAvatar);

    _name.frame = CGRectMake(left, 14, inner, 46);
    _presence.frame = CGRectMake(left, 60, inner, 18);
    _city.frame = CGRectMake(left, 80, inner, 18);

    CGFloat y = 12 + VKProfileAvatar + 12;

    CGFloat tilesWidth = width - 24.0;
    CGFloat tilesHeight = [_counters heightForWidth:tilesWidth];

    _counters.frame = CGRectMake(12, y, tilesWidth, tilesHeight);
    if (tilesHeight > 0) y += tilesHeight + 12;

    CGFloat stripHeight = [_strip heightForWidth:tilesWidth];
    _strip.frame = CGRectMake(12, y, tilesWidth, stripHeight);
    if (stripHeight > 0) y += stripHeight + 12;

    [self askForStripIfNeeded:tilesWidth];

    // Кнопки не во всю ширину: на iPad синяя полоса в семьсот точек
    // выглядит нелепо, а нажимают её всё равно в середину.
    CGFloat row = MIN(width - 24.0, 420.0);
    CGFloat originX = (width - row) / 2.0;

    NSUInteger shown = (_actionButton.hidden ? 0 : 1) + (_messageButton.hidden ? 0 : 1);

    if (shown == 0) {
        y += 4;
    } else if (shown == 1) {
        UIButton *only = _actionButton.hidden ? _messageButton : _actionButton;
        only.frame = CGRectMake(originX, y, row, 40);
        y += 50;
    } else if (row >= 320.0) {
        // Рядом они встают, только если каждой достаётся не меньше
        // полутораста точек: иначе надписи обрезаются до бессмыслицы.
        CGFloat half = (row - 8.0) / 2.0;
        _actionButton.frame = CGRectMake(originX, y, half, 40);
        _messageButton.frame = CGRectMake(originX + half + 8.0, y, half, 40);
        y += 50;
    } else {
        _actionButton.frame = CGRectMake(originX, y, row, 40);
        _messageButton.frame = CGRectMake(originX, y + 48, row, 40);
        y += 98;
    }

    y += 12;

    // Вкладки прижаты к самому низу шапки: между ними и первой записью
    // не должно быть синей полоски, иначе они выглядят оторванными
    // от списка, которым управляют.
    if (!_tabs.hidden) {
        _tabs.frame = CGRectMake(0, y, width, [VKTabStrip height]);
        y += [VKTabStrip height];
    }

    CGRect frame = _header.frame;
    frame.size = CGSizeMake(width, y);

    // Шапка таблицы не пересчитывается сама: чтобы новая высота вступила
    // в силу, её надо поставить заново.
    if (!CGSizeEqualToSize(_header.frame.size, frame.size)) {
        _header.frame = frame;
        self.tableView.tableHeaderView = _header;
    }
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    [self layoutHeader];
}

#pragma mark - Данные

- (void)loadUser {
    BOOL community = (_userId < 0);

    NSMutableDictionary *params = [NSMutableDictionary dictionary];

    if (community) {
        [params setObject:[NSString stringWithFormat:@"%lld", -_userId] forKey:@"group_id"];

        // photo_50 и photo_100 нужны не для страницы, а для диалога: он
        // открывается отсюда и берёт маленькую картинку у этого же объекта.
        [params setObject:@"photo_50,photo_100,photo_200,members_count,status,"
                           "description,is_member,can_message" forKey:@"fields"];
    } else {
        [params setObject:[NSString stringWithFormat:@"%lld", _userId] forKey:@"user_ids"];
        [params setObject:@"photo_200,online,online_app,last_seen,city,status,sex,"
                           "counters,followers_count,friend_status" forKey:@"fields"];
    }

    [[VKApi shared] call:(community ? @"groups.getById" : @"users.get")
                  params:params
              completion:^(id response, NSError *error) {
        NSDictionary *json = nil;

        // groups.getById отвечает то массивом, то словарём с ключом groups —
        // смотря какая версия API.
        if ([response isKindOfClass:[NSArray class]]) {
            json = VKJsonDictionaryAt(response, 0);
        } else if ([response isKindOfClass:[NSDictionary class]]) {
            NSArray *groups = VKJsonArray(response, @"groups");
            json = groups.count > 0 ? VKJsonDictionaryAt(groups, 0) : (NSDictionary *)response;
        }

        if (json == nil) return;

        _user = community ? [VKUser communityFromJson:json] : [VKUser userFromJson:json];

        [self fillHeader];
    }];
}

- (void)fillHeader {
    if (_user == nil) return;

    self.title = [_user displayName];

    _name.text = [_user displayName];
    _presence.text = [_user presenceDescription];
    _city.text = _user.city.length > 0
        ? [NSString stringWithFormat:@"Город: %@", _user.city] : _user.status;

    [VKImageLoader loadURL:_user.photoBig
                 intoImage:_avatar
               placeholder:(_user.isCommunity ? [VKTheme communityPlaceholder]
                                              : [VKTheme avatarPlaceholder])];

    [self fillButtons];

    [self fillCounters];

    // Вкладки нужны там, где на стене бывают чужие записи: у человека
    // и у сообщества, куда пишут посетители. На странице, где пишет
    // только хозяин, обе вкладки показали бы одно и то же.
    _tabs.hidden = NO;

    [self layoutHeader];
}

/**
 * Спросить снимки для ряда — но только один раз на каждую ширину.
 *
 * Зовётся из раскладки, а она случается на каждом повороте и на каждом
 * появлении экрана. Без отметки это был бы запрос в сеть на каждое
 * такое событие.
 */
- (void)askForStripIfNeeded:(CGFloat)width {
    NSInteger count = [VKPhotoStripView countForWidth:width];
    if (count <= 0 || count <= _stripAsked) return;

    _stripAsked = count;

    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%lld", _userId] forKey:@"owner_id"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)count] forKey:@"count"];
    [params setObject:@"1" forKey:@"photo_sizes"];

    [[VKApi shared] call:@"photos.getAll" params:params completion:^(id response, NSError *error) {
        NSArray *items = VKJsonArray(response, @"items");
        if (items.count == 0) return;

        NSMutableArray *photos = [NSMutableArray array];

        for (NSUInteger i = 0; i < items.count; i++) {
            NSDictionary *body = VKJsonDictionaryAt(items, i);
            if (body == nil) continue;

            NSDictionary *wrapper = [NSDictionary dictionaryWithObjectsAndKeys:
                                     @"photo", @"type", body, @"photo", nil];

            NSArray *parsed = [VKAttachment attachmentsFromJson:
                               [NSArray arrayWithObject:wrapper]];
            if (parsed.count > 0) [photos addObject:[parsed objectAtIndex:0]];
        }

        [_strip setPhotos:photos];
        [self layoutHeader];
    }];
}

- (void)openStripAt:(NSInteger)index {
    NSArray *photos = [_strip photos];
    if (photos.count == 0) return;

    VKPhotoViewerController *viewer = [[VKPhotoViewerController alloc]
                                       initWithAttachments:photos
                                                startIndex:index];
    [self presentModalViewController:viewer animated:YES];
}

/// Переключение вкладок стены. `filter=owner` — только записи хозяина
/// страницы, без чужих.
- (void)switchToTab:(NSInteger)index {
    if (_tab == index) return;

    _tab = index;
    [self reload];
}

/// Плитки со счётчиками. Пустые не показываются: `counters` ВКонтакте
/// отдаёт только про своего хозяина, и на чужой странице из всех чисел
/// известны обычно два — друзья и подписчики.
- (void)fillCounters {
    NSMutableArray *tiles = [NSMutableArray array];

    NSArray *names = [NSArray arrayWithObjects:@"друзей", @"подписчиков", @"групп",
                                               @"фото", @"видео", @"аудио", nil];
    NSArray *tags = [NSArray arrayWithObjects:@"friends", @"followers", @"groups",
                                              @"photos", @"videos", @"audios", nil];

    NSArray *values = [NSArray arrayWithObjects:
        [NSNumber numberWithInteger:_user.friendsCount],
        [NSNumber numberWithInteger:_user.followersCount],
        [NSNumber numberWithInteger:_user.groupsCount],
        [NSNumber numberWithInteger:_user.photosCount],
        [NSNumber numberWithInteger:_user.videosCount],
        [NSNumber numberWithInteger:_user.audiosCount], nil];

    for (NSUInteger i = 0; i < values.count; i++) {
        if ([[values objectAtIndex:i] integerValue] <= 0) continue;

        // У сообщества «подписчики» — это его участники, и называть их
        // друзьями или подписчиками страницы было бы неверно.
        NSString *caption = [names objectAtIndex:i];
        if (_user.isCommunity && i == 1) caption = @"подписчиков";

        [tiles addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                          [values objectAtIndex:i], @"value",
                          caption, @"caption",
                          [tags objectAtIndex:i], @"tag", nil]];
    }

    [_counters setCounters:tiles];
}

/// Нажали плитку. Разделы чужой страницы открываются теми же экранами,
/// что и свои, — они все умеют работать с чужим номером. Друзья и
/// сообщества — исключение: эти экраны показывают только своё, поэтому
/// на чужой странице их плитки просто ничего не открывают.
- (void)openSection:(NSString *)what {
    BOOL own = (_userId == [VKSession current].userId);

    UIViewController *screen = nil;

    if ([what isEqualToString:@"photos"]) {
        screen = [[VKPhotosViewController alloc] initWithOwnerId:_userId];
    } else if ([what isEqualToString:@"videos"]) {
        screen = [[VKVideoViewController alloc] initWithOwnerId:_userId];
    } else if ([what isEqualToString:@"audios"]) {
        screen = [[VKAudioViewController alloc] initWithOwnerId:_userId];
    } else if (own && [what isEqualToString:@"friends"]) {
        screen = [[VKFriendsViewController alloc] init];
    } else if (own && [what isEqualToString:@"groups"]) {
        screen = [[VKGroupsViewController alloc] init];
    }

    if (screen == nil) return;

    if ([screen respondsToSelector:@selector(setShowsMenuButton:)]) {
        [(VKListViewController *)screen setShowsMenuButton:NO];
    }

    [self.navigationController pushViewController:screen animated:YES];
}

/// Надписи на кнопках. Считаются заново после каждого действия: подписка
/// меняет не только надпись, но и то, сколько кнопок на экране.
- (void)fillButtons {
    BOOL own = (_userId == [VKSession current].userId);

    // Себе писать нечего и подписываться на себя тоже.
    if (own) {
        _actionButton.hidden = YES;
        _messageButton.hidden = YES;
        [self layoutHeader];
        return;
    }

    _messageButton.hidden = _user.isCommunity && !_user.canMessage;
    [_messageButton setTitle:@"Сообщение" forState:UIControlStateNormal];

    _actionButton.hidden = NO;
    _actionButton.enabled = !_busy;

    NSString *title;
    BOOL primary;

    if (_user.isCommunity) {
        title = _user.isMember ? @"Вы подписаны" : @"Подписаться";
        primary = !_user.isMember;
    } else {
        switch (_user.friendStatus) {
            case 1:  title = @"Заявка отправлена"; primary = NO; break;
            case 2:  title = @"Принять заявку";    primary = YES; break;
            case 3:  title = @"У вас в друзьях";   primary = NO; break;
            default: title = @"Добавить в друзья"; primary = YES; break;
        }
    }

    [_actionButton setTitle:(_busy ? @"Подождите…" : title) forState:UIControlStateNormal];
    [self paintButton:_actionButton primary:primary];

    [self layoutHeader];
}

#pragma mark - Подписка и дружба

- (void)mainAction {
    if (_user == nil || _busy) return;

    _busy = YES;
    [self fillButtons];

    if (_user.isCommunity) {
        [self callGroups:(_user.isMember ? @"groups.leave" : @"groups.join")];
    } else {
        [self callFriends:(_user.friendStatus == 3 || _user.friendStatus == 1
                           ? @"friends.delete" : @"friends.add")];
    }
}

- (void)callGroups:(NSString *)method {
    BOOL leaving = [method isEqualToString:@"groups.leave"];

    NSDictionary *params = [NSDictionary dictionaryWithObject:
                            [NSString stringWithFormat:@"%lld", -_userId] forKey:@"group_id"];

    [[VKApi shared] call:method params:params completion:^(id response, NSError *error) {
        _busy = NO;

        if (error != nil) {
            NSLog(@"[VK2U] %@ не удалось: %@", method, [VKApi describeError:error]);
            [self complain:[VKApi describeError:error]];
        } else {
            _user.isMember = !leaving;

            // Счётчик подписчиков меняется на глазах: иначе кнопка говорит
            // «Вы подписаны», а число осталось прежним, и выглядит это как
            // будто подписка не прошла.
            _user.followersCount += leaving ? -1 : 1;
        }

        [self fillHeader];
    }];
}

- (void)callFriends:(NSString *)method {
    BOOL removing = [method isEqualToString:@"friends.delete"];

    NSDictionary *params = [NSDictionary dictionaryWithObject:
                            [NSString stringWithFormat:@"%lld", _userId] forKey:@"user_id"];

    [[VKApi shared] call:method params:params completion:^(id response, NSError *error) {
        _busy = NO;

        if (error != nil) {
            NSLog(@"[VK2U] %@ не удалось: %@", method, [VKApi describeError:error]);
            [self complain:[VKApi describeError:error]];
        } else if (removing) {
            _user.friendStatus = 0;
            _user.isFriend = NO;
        } else {
            // Ответ friends.add говорит, что вышло: 1 — заявка отправлена,
            // 2 — заявка принята (значит, она уже была к нам), 4 — заявка
            // повторена. Друзьями мы становимся только во втором случае.
            NSInteger outcome = [response respondsToSelector:@selector(integerValue)]
                ? [response integerValue] : 1;

            _user.friendStatus = (outcome == 2) ? 3 : 1;
            _user.isFriend = (outcome == 2);
        }

        [self fillHeader];
    }];
}

- (void)complain:(NSString *)message {
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:nil
                                                    message:message
                                                   delegate:nil
                                          cancelButtonTitle:@"Понятно"
                                          otherButtonTitles:nil];
    [alert show];
}

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%lld", _userId] forKey:@"owner_id"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)offset] forKey:@"offset"];
    [params setObject:@"1" forKey:@"extended"];
    if (_tab == 1) [params setObject:@"owner" forKey:@"filter"];

    [[VKApi shared] call:@"wall.get" params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        NSArray *posts = [VKPost postsFromResponse:response];
        NSInteger total = VKJsonInteger(response, @"count");

        completion(posts, offset + (NSInteger)posts.count < total, nil);
    }];
}

- (NSString *)emptyMessage {
    return @"На стене пусто";
}

#pragma mark - Действия

- (void)openChat {
    NSString *title = _user != nil ? [_user displayName] : @"Диалог";

    VKChatViewController *chat = [[VKChatViewController alloc] initWithPeerId:_userId
                                                                        title:title
                                                                        photo:_user.photo];
    [self.navigationController pushViewController:chat animated:YES];
}

- (void)openPhotos {
    VKPhotosViewController *photos = [[VKPhotosViewController alloc] initWithOwnerId:_userId];
    photos.showsMenuButton = NO;
    [self.navigationController pushViewController:photos animated:YES];
}

- (void)openAvatar {
    if (_user.photoBig.length == 0) return;

    VKAttachment *photo = [[VKAttachment alloc] init];
    photo.type = VKAttachmentTypePhoto;
    photo.url = _user.photoBig;
    photo.previewURL = _user.photoBig;

    VKPhotoViewerController *viewer = [[VKPhotoViewerController alloc]
                                       initWithAttachments:[NSArray arrayWithObject:photo]
                                                startIndex:0];
    [self presentModalViewController:viewer animated:YES];
}

/// Нажали на вложение в записи. Что с ним делать, решает один
/// на всё приложение VKAttachmentOpener: у ленты, страницы и переписки
/// правила одни и те же.
- (void)openAttachment:(VKAttachment *)attachment fromPost:(VKPost *)post {
    NSArray *neighbours = post.attachments.count > 0
        ? post.attachments : post.repostAttachments;

    [VKAttachmentOpener open:attachment neighbours:neighbours from:self];
}

#pragma mark - Таблица

- (NSString *)keyForPost:(VKPost *)post {
    return [NSString stringWithFormat:@"%lld_%lld", post.ownerId, post.postId];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    VKPost *post = [self.items objectAtIndex:indexPath.row];

    return [VKPostCell heightForPost:post
                               width:tableView.bounds.size.width
                            expanded:[_expanded containsObject:[self keyForPost:post]]];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"post";

    VKPostCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKPostCell alloc] initWithStyle:UITableViewCellStyleDefault
                                  reuseIdentifier:identifier];
    }

    VKPost *post = [self.items objectAtIndex:indexPath.row];
    NSString *key = [self keyForPost:post];

    [cell fillWithPost:post expanded:[_expanded containsObject:key]];

    cell.onExpand = ^{
        [_expanded addObject:key];
        [tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:indexPath]
                          withRowAnimation:UITableViewRowAnimationNone];
    };

    cell.onAuthor = nil;

    // Ссылка на запись, человека или сообщество открывается своим экраном,
    // прочее — браузером (см. VKLinkRouter.h).
    // Комментарии — страницей записи, сразу на них.
    cell.onComments = ^{
        VKPostPageViewController *page = [[VKPostPageViewController alloc] initWithPost:post];
        page.startsAtComments = YES;
        [self.navigationController pushViewController:page animated:YES];
    };

    cell.onLink = ^(NSString *address) {
        [VKLinkRouter open:address from:self];
    };

    cell.onAttachment = ^(VKAttachment *attachment) {
        [self openAttachment:attachment fromPost:post];
    };

    cell.onPhoto = ^(NSInteger index) {
        NSArray *attachments = post.attachments.count > 0
            ? post.attachments : post.repostAttachments;

        for (NSUInteger i = 0; i < attachments.count; i++) {
            VKAttachment *attachment = [attachments objectAtIndex:i];

            if ([attachment showsAsPicture]) {
                [VKAttachmentOpener open:attachment neighbours:attachments from:self];
                return;
            }
        }
    };

    return cell;
}

@end
