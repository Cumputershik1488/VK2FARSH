//
//  VKVideoPageViewController.m
//

#import "VKVideoPageViewController.h"
#import "VKVideoPlayerView.h"
#import "VKVideoFullscreenController.h"
#import "VKCommentCell.h"
#import "VKLinkedTextView.h"

#import "VKVideo.h"
#import "VKComment.h"
#import "VKAttachment.h"
#import "VKAttachmentOpener.h"
#import "VKVideoPlayer.h"

#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKFormat.h"
#import "VKSettings.h"
#import "VKLinkRouter.h"

static const NSInteger VKVideoCommentsPage = 30;
static const CGFloat VKVideoSidePadding = 12.0;

@interface VKVideoPageViewController () <UITableViewDataSource, UITableViewDelegate,
                                         UIActionSheetDelegate, UIAlertViewDelegate>
@end

@implementation VKVideoPageViewController {
    VKAttachment *_source;
    VKVideo *_video;

    UITableView *_table;
    UIView *_header;
    VKVideoPlayerView *_player;

    UILabel *_titleLabel;
    UILabel *_stats;
    VKLinkedTextView *_text;
    UIButton *_like;
    UIButton *_comment;
    UIButton *_repost;
    UILabel *_commentsHeader;
    UIView *_separator;

    UIActivityIndicatorView *_spinner;

    NSMutableArray *_comments;
    NSInteger _commentsTotal;
    BOOL _loadingComments;
    BOOL _commentsLoaded;

    /// Какие качества показаны в листке выбора — в порядке кнопок.
    NSArray *_qualityChoices;
    UIActionSheet *_qualitySheet;
    UIActionSheet *_linkSheet;
    UIAlertView *_externalAlert;
    UIAlertView *_repostAlert;
    NSString *_externalAddress;

    /// Высота шапки, которую таблица уже знает. Присваивать ей шапку
    /// заново на каждой раскладке незачем: это сбрасывает прокрутку.
    CGFloat _headerHeight;

    /// Экран с развёрнутым кадром, пока он показан.
    VKVideoFullscreenController *_fullscreen;
}

- (id)initWithAttachment:(VKAttachment *)attachment {
    self = [super init];
    if (self == nil) return nil;

    _source = attachment;
    _comments = [NSMutableArray array];

    return self;
}

#pragma mark - Экран

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Видеозапись";
    self.view.backgroundColor = [VKTheme listBackground];

    _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self;
    _table.delegate = self;
    _table.backgroundColor = [VKTheme listBackground];
    _table.separatorStyle = UITableViewCellSeparatorStyleSingleLine;

    // В духе iOS 6 разделитель нарисован в подложке строки (см. ниже).
    if ([VKTheme skeuomorphic]) _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.view addSubview:_table];

    [self buildHeader];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                UIActivityIndicatorViewStyleGray];
    _spinner.center = CGPointMake(self.view.bounds.size.width / 2,
                                  self.view.bounds.size.height / 2);
    _spinner.autoresizingMask = (UIViewAutoresizingFlexibleLeftMargin |
                                 UIViewAutoresizingFlexibleRightMargin |
                                 UIViewAutoresizingFlexibleTopMargin |
                                 UIViewAutoresizingFlexibleBottomMargin);
    [self.view addSubview:_spinner];

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Ссылка"
                                         style:UIBarButtonItemStyleBordered
                                        target:self
                                        action:@selector(linkTapped)];

    [self load];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    // Пока кадр развёрнут, он живёт на другом экране и здесь его нет.
    if (_fullscreen != nil) return;

    _table.contentInset = UIEdgeInsetsMake([VKTheme topInsetForViewController:self], 0, 0, 0);
    [self layoutHeader];
}

#pragma mark - Полный экран

/**
 * Развернуть кадр на весь экран и обратно.
 *
 * Отдельным экраном, а не растягиванием на месте. Растягивать пробовал
 * дважды, и оба раза упиралось в одно: кадр живёт в шапке списка, то есть
 * внутри прокрутки, и, чтобы закрыть им экран, приходится двигать чужие
 * раскладки — свою страницу, полосу заголовка, полосу состояния. Каждая
 * из них потом возвращалась по-своему: то белая лента над записью,
 * то полоса состояния поверх заголовка, пока не повернёшь устройство.
 *
 * Показанный экран система и покажет, и уберёт сама, ничего вокруг
 * не трогая. Кадр туда переезжает во временное пользование —
 * проигрыватель при этом не перезапускается.
 */
- (void)toggleFullscreen {
    if (_fullscreen != nil) {
        [self leaveFullscreen];
        return;
    }

    _fullscreen = [[VKVideoFullscreenController alloc] initWithPlayer:_player];

    if ([self respondsToSelector:@selector(presentViewController:animated:completion:)]) {
        [self presentViewController:_fullscreen animated:YES completion:NULL];
    } else {
        [self presentModalViewController:_fullscreen animated:YES];
    }
}

- (void)leaveFullscreen {
    if (_fullscreen == nil) return;

    if ([self respondsToSelector:@selector(dismissViewControllerAnimated:completion:)]) {
        [self dismissViewControllerAnimated:YES completion:NULL];
    } else {
        [self dismissModalViewControllerAnimated:YES];
    }

    _fullscreen = nil;

    // Кадр возвращается в шапку и встаёт на своё место в её раскладке.
    _player.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_header addSubview:_player];

    _headerHeight = 0;
    [self layoutHeader];
}

#pragma mark - Повороты

/*
 * Повороты те же, что у всего приложения.
 *
 * Запирать страницу в портрет, пока кадр не развёрнут, я пробовал
 * и передумал: остальные экраны у нас поворачиваются, и одна страница,
 * которая вдруг отказывается, выглядит поломкой. А развёрнутому кадру
 * альбомное положение и так доступно — оно разрешено везде.
 */
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    return orientation != UIInterfaceOrientationPortraitUpsideDown;
}

- (BOOL)shouldAutorotate { return YES; }

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad
        ? UIInterfaceOrientationMaskAll
        : UIInterfaceOrientationMaskAllButUpsideDown;
}

/**
 * Уходим со страницы — запись останавливается.
 *
 * Иначе она продолжает качаться и звучать уже из списка, и найти,
 * что именно звучит, человеку негде.
 *
 * Но «ушли» и «нас накрыли» — разное: просмотрщик снимков из комментария
 * открывается поверх, и запись под ним останавливать незачем. Отличаем
 * по стопке: если нас в ней больше нет, значит нажали «назад».
 */
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];

    UINavigationController *stack = self.navigationController;

    if (stack == nil || ![stack.viewControllers containsObject:self]) {
        [_player stop];

        // Уходим развёрнутыми — экран с кадром надо убрать, иначе
        // он останется висеть поверх того, куда вернулись.
        [self leaveFullscreen];
    }
}

#pragma mark - Шапка

- (void)buildHeader {
    _header = [[UIView alloc] initWithFrame:CGRectZero];
    _header.backgroundColor = [VKTheme listBackground];

    _player = [[VKVideoPlayerView alloc] initWithFrame:CGRectZero];

    __weak VKVideoPageViewController *page = self;
    _player.onQualityTap = ^{ [page askQuality]; };
    _player.onStartTap = ^{ [page startPlaying]; };
    _player.onFullscreen = ^{ [page toggleFullscreen]; };

    [_header addSubview:_player];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.font = [UIFont boldSystemFontOfSize:16.0];
    _titleLabel.textColor = [VKTheme primaryText];
    _titleLabel.numberOfLines = 0;
    _titleLabel.text = _source.title;
    [_header addSubview:_titleLabel];

    _stats = [[UILabel alloc] initWithFrame:CGRectZero];
    _stats.backgroundColor = [UIColor clearColor];
    _stats.font = [UIFont systemFontOfSize:12.0];
    _stats.textColor = [VKTheme secondaryText];
    [_header addSubview:_stats];

    _like = [self counterButtonWithIcon:@"like" action:@selector(likeTapped)];
    _comment = [self counterButtonWithIcon:@"comment" action:@selector(commentsTapped)];
    _repost = [self counterButtonWithIcon:@"repost" action:@selector(repostTapped)];

    _text = [[VKLinkedTextView alloc] initWithFrame:CGRectZero];
    // Ссылки из описания — своим экраном, где он есть. Пункт «Открыть
    // в браузере» в меню ссылки по-прежнему идёт в браузер: там это
    // прямая просьба.
    _text.onLink = ^(NSString *address) { [VKLinkRouter open:address from:page]; };
    [_header addSubview:_text];

    _separator = [VKTheme separatorLineWithFrame:CGRectZero];
    [_header addSubview:_separator];

    _commentsHeader = [[UILabel alloc] initWithFrame:CGRectZero];
    _commentsHeader.backgroundColor = [VKTheme pageBackground];
    _commentsHeader.font = [VKTheme boldSubtitleFont];
    _commentsHeader.textColor = [VKTheme secondaryText];
    _commentsHeader.text = @"   Комментарии";
    [_header addSubview:_commentsHeader];

    _table.tableHeaderView = _header;
}

- (UIButton *)counterButtonWithIcon:(NSString *)icon action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

    [button setImage:[VKIcons iconNamed:icon size:20.0 color:[VKTheme secondaryText]]
            forState:UIControlStateNormal];
    [button setTitleColor:[VKTheme secondaryText] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:13.0];

    // Отступ между значком и числом — иначе они слипаются. titleEdgeInsets
    // здесь надёжнее, чем пробел в начале строки: у пробела ширина зависит
    // от шрифта.
    button.titleEdgeInsets = UIEdgeInsetsMake(0, 6.0, 0, 0);

    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_header addSubview:button];

    return button;
}

- (void)layoutHeader {
    CGFloat width = self.view.bounds.size.width;
    if (width <= 0) return;

    CGFloat inner = width - VKVideoSidePadding * 2;
    CGFloat y = 0.0;

    _player.frame = CGRectMake(0, 0, width, [VKVideoPlayerView heightForWidth:width]);
    y += _player.frame.size.height;

    y += 10.0;

    CGSize titleSize = [_titleLabel.text sizeWithFont:_titleLabel.font
                                    constrainedToSize:CGSizeMake(inner, 10000)
                                        lineBreakMode:NSLineBreakByWordWrapping];

    _titleLabel.frame = CGRectMake(VKVideoSidePadding, y, inner, ceilf(titleSize.height));
    y += ceilf(titleSize.height) + 4.0;

    _stats.frame = CGRectMake(VKVideoSidePadding, y, inner, 16.0);
    y += 20.0;

    // Счётчики в ряд: три кнопки одинаковой ширины по трети строки.
    CGFloat third = inner / 3.0;
    _like.frame = CGRectMake(VKVideoSidePadding, y, third, 32.0);
    _comment.frame = CGRectMake(VKVideoSidePadding + third, y, third, 32.0);
    _repost.frame = CGRectMake(VKVideoSidePadding + third * 2, y, third, 32.0);
    y += 36.0;

    CGFloat textHeight = 0.0;
    if (_video.text.length > 0) {
        textHeight = [VKLinkedTextView heightForText:_video.text
                                                font:[VKTheme bodyFont]
                                               width:inner];
    }

    _text.frame = CGRectMake(VKVideoSidePadding, y, inner, textHeight);
    if (textHeight > 0) y += textHeight + 10.0;

    // Линия толщиной ровно в одну точку экрана: на Retina это половина
    // «точки раскладки», и полновесная линия выглядела бы жирной.
    CGFloat hairline = 1.0 / [UIScreen mainScreen].scale;
    _separator.frame = CGRectMake(0, y, width, hairline);
    y += hairline;

    _commentsHeader.frame = CGRectMake(0, y, width, 26.0);
    y += 26.0;

    _header.frame = CGRectMake(0, 0, width, y);

    // Таблица берёт высоту шапки один раз, при присвоении: без повторного
    // присвоения она осталась бы прежней, и содержимое налезло бы на шапку.
    // Но только когда высота и правда изменилась — иначе таблица теряет
    // место прокрутки на каждом повороте пальца.
    if (y != _headerHeight) {
        _headerHeight = y;
        _table.tableHeaderView = _header;
    }
}

- (void)fillHeader {
    _titleLabel.text = _video.title.length > 0 ? _video.title : _source.title;

    NSMutableArray *parts = [NSMutableArray array];

    if (_video.views > 0) {
        [parts addObject:[NSString stringWithFormat:@"%@ %@", VKFormatCount(_video.views),
                          VKPlural(_video.views, @"просмотр", @"просмотра", @"просмотров")]];
    }

    if (_video.date > 0) [parts addObject:VKFormatFullDate(_video.date)];

    _stats.text = [parts componentsJoinedByString:@" · "];

    [_text setText:_video.text font:[VKTheme bodyFont] color:[VKTheme primaryText]];

    [self fillCounters];
    [self layoutHeader];
}

- (void)fillCommentsHeader {
    _commentsHeader.text = _commentsTotal > 0
        ? [NSString stringWithFormat:@"   Комментарии — %@", VKFormatCount(_commentsTotal)]
        : @"   Комментарии";
}

- (void)fillCounters {
    [_like setTitle:VKFormatCount(_video.likesCount) forState:UIControlStateNormal];
    [_comment setTitle:VKFormatCount(_video.commentsCount) forState:UIControlStateNormal];
    [_repost setTitle:VKFormatCount(_video.repostsCount) forState:UIControlStateNormal];

    UIColor *liked = _video.userLikes
        ? [UIColor colorWithRed:0.9 green:0.25 blue:0.25 alpha:1.0]
        : [VKTheme secondaryText];

    [_like setImage:[VKIcons iconNamed:@"like" size:20.0 color:liked]
           forState:UIControlStateNormal];
    [_like setTitleColor:liked forState:UIControlStateNormal];
}

#pragma mark - Данные

- (void)load {
    [_spinner startAnimating];

    NSString *identifier = [NSString stringWithFormat:@"%lld_%lld",
                            _source.ownerId, _source.itemId];
    if (_source.accessKey.length > 0) {
        identifier = [identifier stringByAppendingFormat:@"_%@", _source.accessKey];
    }

    NSDictionary *params = [NSDictionary dictionaryWithObjectsAndKeys:
                            identifier, @"videos",
                            @"1", @"extended",
                            nil];

    __weak VKVideoPageViewController *page = self;

    [[VKApi shared] call:@"video.get" params:params completion:^(id response, NSError *error) {
        [page videoLoaded:response error:error];
    }];
}

- (void)videoLoaded:(id)response error:(NSError *)error {
    [_spinner stopAnimating];

    NSDictionary *body = VKJsonDictionaryAt(VKJsonArray(response, @"items"), 0);

    if (body == nil) {
        // Записи из ленты часто не отдаются по video.get: право на них даёт
        // запись на стене, а не отдельный ключ доступа. Страница чужого
        // проигрывателя в этом случае — единственный путь, и она была
        // в самом вложении.
        if (_source.playerURL.length > 0) {
            [self offerExternal:_source.playerURL];
            return;
        }

        [VKVideoPlayer showMessage:[VKApi describeError:error]];
        return;
    }

    _video = [VKVideo videoFromJson:body];
    [_player setVideo:_video];
    [self fillHeader];

    if ([_video hasFiles]) {
        [self startPlaying];
    } else if (_video.restrictionTitle.length > 0) {
        // Сервер сам объяснил, почему показать нечего: запись ещё
        // обрабатывается, закрыта возрастом, убрана правообладателем.
        // Его словами это и говорим.
        [self showRestriction];
    } else {
        NSString *external = _video.playerURL.length > 0 ? _video.playerURL : _source.playerURL;

        if (external.length > 0) {
            [self offerExternal:external];
        } else {
            [VKVideoPlayer showMessage:@"Эту запись не получится показать"];
        }
    }

    [self loadComments];
}

/// Начать показ в том качестве, что выбрано в настройках. Спрашивать
/// при каждом открытии незачем: кнопка качества и так на виду — рядом
/// с перемоткой.
- (void)startPlaying {
    if (![_video hasFiles]) return;

    [_player playQuality:[VKSettings videoQuality]];
}

- (void)loadComments {
    if (_loadingComments || _video == nil) return;

    _loadingComments = YES;

    NSDictionary *params = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSString stringWithFormat:@"%lld", _video.ownerId], @"owner_id",
        [NSString stringWithFormat:@"%lld", _video.videoId], @"video_id",
        [NSString stringWithFormat:@"%ld", (long)VKVideoCommentsPage], @"count",
        [NSString stringWithFormat:@"%lu", (unsigned long)_comments.count], @"offset",
        @"asc", @"sort",
        @"1", @"need_likes",
        @"1", @"extended",
        @"photo_100,first_name,last_name", @"fields",
        nil];

    __weak VKVideoPageViewController *page = self;

    [[VKApi shared] call:@"video.getComments" params:params
              completion:^(id response, NSError *error) {
        [page commentsLoaded:response error:error];
    }];
}

- (void)commentsLoaded:(id)response error:(NSError *)error {
    _loadingComments = NO;
    _commentsLoaded = YES;

    if (![response isKindOfClass:[NSDictionary class]]) {
        // Комментарии бывают закрыты владельцем — это не поломка,
        // и кричать об этом окном незачем.
        NSLog(@"[VK2U/видео] комментарии не пришли: %@", [VKApi describeError:error]);
        [_table reloadData];
        return;
    }

    _commentsTotal = VKJsonInteger(response, @"count");
    [_comments addObjectsFromArray:[VKComment commentsFromResponse:response]];

    [self fillCommentsHeader];
    [_table reloadData];
}

- (BOOL)hasMoreComments {
    return (NSInteger)_comments.count < _commentsTotal;
}

#pragma mark - Качество

- (void)askQuality {
    NSArray *available = [_video qualities];
    if (available.count == 0) return;

    _qualityChoices = available;

    _qualitySheet = [[UIActionSheet alloc] initWithTitle:@"Качество"
                                                delegate:self
                                       cancelButtonTitle:nil
                                  destructiveButtonTitle:nil
                                       otherButtonTitles:nil];

    for (NSInteger i = (NSInteger)available.count - 1; i >= 0; i--) {
        NSInteger quality = [[available objectAtIndex:(NSUInteger)i] integerValue];

        NSString *name = [NSString stringWithFormat:@"%ldp", (long)quality];
        if (quality == _player.quality) name = [name stringByAppendingString:@" ✓"];

        [_qualitySheet addButtonWithTitle:name];
    }

    _qualitySheet.cancelButtonIndex = [_qualitySheet addButtonWithTitle:@"Отмена"];

    [_qualitySheet showInView:self.view];
}

- (void)chooseQualityAt:(NSInteger)index {
    // Кнопки идут от большего к меньшему, а список — наоборот.
    NSInteger position = (NSInteger)_qualityChoices.count - 1 - index;
    if (position < 0 || position >= (NSInteger)_qualityChoices.count) return;

    NSInteger quality = [[_qualityChoices objectAtIndex:(NSUInteger)position] integerValue];

    // Выбранное здесь становится обычным: следующая запись откроется
    // сразу в нём, и лазить за этим в настройки не придётся.
    [VKSettings setVideoQuality:quality];

    [_player playQuality:quality];
}

#pragma mark - Кнопки

- (void)likeTapped {
    if (_video == nil || !_video.canLike) return;

    BOOL liked = _video.userLikes;

    // Считаем сразу, не дожидаясь ответа: сеть на телефоне бывает
    // медленной, а кнопка, которая полсекунды не отзывается, кажется
    // сломанной. Ответ поправит число, если мы ошиблись.
    _video.userLikes = !liked;
    _video.likesCount = MAX((NSInteger)0, _video.likesCount + (liked ? -1 : 1));
    [self fillCounters];

    NSDictionary *params = [NSDictionary dictionaryWithObjectsAndKeys:
        @"video", @"type",
        [NSString stringWithFormat:@"%lld", _video.ownerId], @"owner_id",
        [NSString stringWithFormat:@"%lld", _video.videoId], @"item_id",
        (_video.accessKey.length > 0 ? _video.accessKey : @""), @"access_key",
        nil];

    __weak VKVideoPageViewController *page = self;

    [[VKApi shared] call:(liked ? @"likes.delete" : @"likes.add") params:params
              completion:^(id response, NSError *error) {
        [page likeAnswered:response error:error];
    }];
}

- (void)likeAnswered:(id)response error:(NSError *)error {
    if (![response isKindOfClass:[NSDictionary class]]) {
        NSLog(@"[VK2U/видео] отметка не прошла: %@", [VKApi describeError:error]);
        return;
    }

    _video.likesCount = VKJsonInteger(response, @"likes");
    [self fillCounters];
}

- (void)commentsTapped {
    if (_comments.count == 0) return;

    [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]
                  atScrollPosition:UITableViewScrollPositionTop
                          animated:YES];
}

- (void)repostTapped {
    if (_video == nil || !_video.canRepost) return;

    _repostAlert = [[UIAlertView alloc] initWithTitle:@"Поделиться записью?"
                                              message:@"Она появится у вас на стене."
                                             delegate:self
                                    cancelButtonTitle:@"Отмена"
                                    otherButtonTitles:@"Поделиться", nil];
    [_repostAlert show];
}

- (void)repost {
    NSString *object = [NSString stringWithFormat:@"video%lld_%lld",
                        _video.ownerId, _video.videoId];

    NSDictionary *params = [NSDictionary dictionaryWithObject:object forKey:@"object"];

    __weak VKVideoPageViewController *page = self;

    [[VKApi shared] call:@"wall.repost" params:params completion:^(id response, NSError *error) {
        [page repostAnswered:response error:error];
    }];
}

- (void)repostAnswered:(id)response error:(NSError *)error {
    if (![response isKindOfClass:[NSDictionary class]]) {
        [VKVideoPlayer showMessage:[VKApi describeError:error]];
        return;
    }

    _video.repostsCount = MAX(_video.repostsCount + 1, VKJsonInteger(response, @"reposts_count"));
    [self fillCounters];
}

- (NSString *)webAddress {
    return [NSString stringWithFormat:@"https://vk.com/video%lld_%lld",
            _source.ownerId, _source.itemId];
}

- (void)linkTapped {
    _linkSheet = [[UIActionSheet alloc] initWithTitle:[self webAddress]
                                             delegate:self
                                    cancelButtonTitle:@"Отмена"
                               destructiveButtonTitle:nil
                                    otherButtonTitles:@"Открыть в браузере",
                                                      @"Скопировать ссылку", nil];
    [_linkSheet showInView:self.view];
}

- (void)openAddress:(NSString *)address {
    NSURL *url = [NSURL URLWithString:address];
    if (url != nil) [[UIApplication sharedApplication] openURL:url];
}

- (void)showRestriction {
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:_video.restrictionTitle
                                                    message:_video.restrictionText
                                                   delegate:nil
                                          cancelButtonTitle:@"Понятно"
                                          otherButtonTitles:nil];
    [alert show];
}

- (void)offerExternal:(NSString *)address {
    _externalAlert = [[UIAlertView alloc] initWithTitle:@"Запись с другой площадки"
                                                message:@"Показать её умеет только браузер: "
                                                         "у неё не файл, а страница с проигрывателем."
                                               delegate:self
                                      cancelButtonTitle:@"Отмена"
                                      otherButtonTitles:@"Открыть", nil];

    _externalAddress = [address copy];

    [_externalAlert show];
}

#pragma mark - Листки и окна

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index == sheet.cancelButtonIndex) return;

    if (sheet == _qualitySheet) {
        [self chooseQualityAt:index];
        return;
    }

    if (sheet == _linkSheet) {
        if (index == 0) {
            [self openAddress:[self webAddress]];
        } else {
            [[UIPasteboard generalPasteboard] setString:[self webAddress]];
        }
    }
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    if (alert == _externalAlert) {
        if (index == 1) [VKVideoPlayer openExternal:_externalAddress];
        return;
    }

    if (alert == _repostAlert) {
        if (index == 1) [self repost];
    }
}

#pragma mark - Таблица

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (_comments.count == 0) return _commentsLoaded ? 1 : 0;
    return (NSInteger)_comments.count + ([self hasMoreComments] ? 1 : 0);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (_comments.count == 0) return 60.0;
    if (indexPath.row >= (NSInteger)_comments.count) return 44.0;

    VKComment *comment = [_comments objectAtIndex:(NSUInteger)indexPath.row];
    return [VKCommentCell heightForComment:comment width:tableView.bounds.size.width];
}

/// Строки здесь — комментарии: плеер и описание живут в шапке таблицы.
- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    [VKTheme applyListRowStyleTo:cell];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (_comments.count == 0 || indexPath.row >= (NSInteger)_comments.count) {
        static NSString *plain = @"plain";

        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:plain];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                          reuseIdentifier:plain];
            cell.textLabel.font = [UIFont systemFontOfSize:14.0];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
        }

        if (_comments.count == 0) {
            cell.textLabel.text = @"Комментариев пока нет";
            cell.textLabel.textColor = [VKTheme secondaryText];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = @"Показать ещё";
            cell.textLabel.textColor = [VKTheme blue];
            cell.selectionStyle = UITableViewCellSelectionStyleBlue;
        }

        return cell;
    }

    static NSString *identifier = @"comment";

    VKCommentCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKCommentCell alloc] initWithStyle:UITableViewCellStyleDefault
                                    reuseIdentifier:identifier];
    }

    VKComment *comment = [_comments objectAtIndex:(NSUInteger)indexPath.row];
    [cell fillWithComment:comment];

    __weak VKVideoPageViewController *page = self;

    cell.onAttachment = ^(NSInteger index) {
        [page openAttachmentAt:index ofComment:comment];
    };

    return cell;
}

- (void)openAttachmentAt:(NSInteger)index ofComment:(VKComment *)comment {
    if (index < 0 || index >= (NSInteger)comment.attachments.count) return;

    [VKAttachmentOpener open:[comment.attachments objectAtIndex:(NSUInteger)index]
                  neighbours:comment.attachments
                        from:self];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (_comments.count > 0 && indexPath.row >= (NSInteger)_comments.count) {
        [self loadComments];
    }
}

@end
