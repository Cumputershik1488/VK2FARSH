//
//  VKPostCell.m
//

#import "VKPostCell.h"
#import "VKVideoOverlayView.h"
#import "VKPost.h"
#import "VKUser.h"
#import "VKAttachment.h"
#import "VKLinkedTextView.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKImageLoader.h"
#import "VKFormat.h"

static const CGFloat VKPostPadding = 12.0;
static const CGFloat VKPostAvatar = 40.0;
static const CGFloat VKPostHeaderHeight = 58.0;
static const CGFloat VKPostActionsHeight = 42.0;
static const CGFloat VKPostRowHeight = 44.0;
static const CGFloat VKPostExpandHeight = 22.0;

/// Шапка записи по макету Figma (VKTheme, «Макет Figma»): панель 66 точек,
/// аватар 45 на отступе 11, текст на семь точек ниже панели.
static const CGFloat VKClassicPanel = 66.0;

/**
 * Размеры карточки: свои у обычного вида и у макета в духе iOS 6.
 *
 * В макете карточки идут встык, без серой отбивки: границу между ними
 * рисует сама панель шапки — тёмной линией по верху. Кнопки под записью —
 * небольшие плашки в 22 точки, как в клиенте ВКонтакте для iOS 6.
 */
typedef struct {
    CGFloat padding;
    CGFloat avatar;
    CGFloat header;    // от верха карточки до текста
    CGFloat actions;   // строка кнопок
    CGFloat gap;       // отбивка под карточкой
} VKPostMetrics;

static VKPostMetrics VKMetrics(void) {
    VKPostMetrics metrics;

    if ([VKTheme skeuomorphic]) {
        metrics.padding = 11.0;
        metrics.avatar = 45.0;
        metrics.header = VKClassicPanel + 7.0;
        metrics.actions = 2.0 + 22.0 + 10.0;
        metrics.gap = 0.0;
    } else {
        metrics.padding = VKPostPadding;
        metrics.avatar = VKPostAvatar;
        metrics.header = VKPostHeaderHeight;
        metrics.actions = VKPostActionsHeight;
        metrics.gap = 8.0;
    }

    return metrics;
}

static UIFont *VKPostFont(void) {
    return [VKTheme skeuomorphic] ? [VKTheme classicFontOfSize:14.0 weight:0] : [VKTheme bodyFont];
}

static UIColor *VKPostColor(int hex) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0
                           green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0
                           alpha:1.0];
}

/// До скольки строк текст показывается целиком. Дальше — «Показать
/// полностью»: у ВКонтакте попадаются записи на десять экранов, и список,
/// в котором одна карточка занимает всю прокрутку, листать невозможно.
static const NSInteger VKPostCollapsedLines = 10;

typedef struct {
    CGFloat textHeight;
    CGFloat imageHeight;
    CGFloat rowsHeight;
    CGFloat repostHeight;
    BOOL truncated;
    int rows;
    CGFloat total;
} VKPostLayout;

@implementation VKPostCell {
    UIImageView *_avatar;
    UILabel *_author;
    UILabel *_date;
    VKLinkedTextView *_text;
    UILabel *_expand;
    UIImageView *_picture;
    VKVideoOverlayView *_videoOverlay;
    UILabel *_pictureBadge;      // «+3» на первой фотографии, если их больше
    UILabel *_repost;
    NSMutableArray *_rowViews;
    NSUInteger _textLength;       // длина текста: вид её не хранит
    NSMutableArray *_rowAttachments;   // вложение под каждой строкой — для нажатия

    UIView *_actions;
    UIButton *_commentButton;
    UIButton *_repostButton;
    UIButton *_likeButton;
    UILabel *_views;

    // Только в макете Figma.
    BOOL _classic;
    UIImageView *_header;
    UIImageView *_chevron;

    VKPost *_post;
    BOOL _expanded;
}

#pragma mark - Расчёт

+ (VKPostLayout)layoutForPost:(VKPost *)post width:(CGFloat)width expanded:(BOOL)expanded {
    VKPostLayout layout;
    memset(&layout, 0, sizeof(layout));

    VKPostMetrics metrics = VKMetrics();

    CGFloat inner = width - metrics.padding * 2;
    CGFloat height = metrics.header;

    NSString *text = post.text;

    // У репоста показываем и своё слово, и то, что переслали: без второго
    // запись превращается в пустую карточку с одной фамилией.
    if (post.repostAuthorName.length > 0) {
        layout.repostHeight = 20.0;
        height += layout.repostHeight;

        if (text.length == 0) text = post.repostText;
    }

    if (text.length > 0) {
        UIFont *font = VKPostFont();
        // Высота считается тем же кодом, что и рисует, — иначе последняя
        // строка обрезается на пол-пикселя.
        CGFloat fullHeight = [VKLinkedTextView heightForText:text font:font width:inner];
        CGSize full = CGSizeMake(inner, fullHeight);

        CGFloat limit = font.lineHeight * VKPostCollapsedLines;

        if (!expanded && full.height > limit) {
            layout.textHeight = limit;
            layout.truncated = YES;
        } else {
            layout.textHeight = full.height;
        }

        height += layout.textHeight + 6.0;
        if (layout.truncated) height += VKPostExpandHeight;
    }

    NSArray *attachments = post.attachments.count > 0 ? post.attachments : post.repostAttachments;

    for (NSUInteger i = 0; i < attachments.count; i++) {
        VKAttachment *attachment = [attachments objectAtIndex:i];

        // Крупно или строкой — решает само вложение: список видов один
        // на ленту и переписку (см. VKAttachment showsAsPicture).
        BOOL picture = [attachment showsAsPicture];

        if (picture && layout.imageHeight == 0) {
            CGFloat ratio = 0.6;
            if (attachment.previewWidth > 0 && attachment.previewHeight > 0) {
                ratio = attachment.previewHeight / attachment.previewWidth;
            }

            // Выше предела не рисуем: вертикальные снимки иначе занимают
            // всю прокрутку, и лента перестаёт листаться. У стикера
            // и граффити предел свой — см. maximumPictureHeight.
            layout.imageHeight = MIN(width * ratio, [attachment maximumPictureHeight]);
            height += layout.imageHeight + 6.0;

            // Под картинкой ещё строка с названием — у всего, кроме
            // самой фотографии и граффити: у них подписи нет. У записи
            // её тоже нет: название и длительность лежат прямо на кадре
            // (см. VKVideoOverlayView.h).
            if (attachment.type != VKAttachmentTypePhoto
                && attachment.type != VKAttachmentTypeGraffiti
                && attachment.type != VKAttachmentTypeSticker
                && ![attachment showsAsVideoFrame]) {
                layout.rows++;
            }
        } else if (attachment.type == VKAttachmentTypePhoto) {
            // Остальные фотографии строками не показываются: их число
            // написано в углу первой. Пять строк «Фотография» под снимком —
            // это ровно то, что было видно на первом живом запуске.
            continue;
        } else {
            layout.rows++;
        }
    }

    if (layout.rows > 0) {
        layout.rowsHeight = VKPostRowHeight * layout.rows;
        height += layout.rowsHeight;
    }

    height += metrics.actions;

    layout.total = height + metrics.gap;   // отбивка между карточками
    return layout;
}

+ (CGFloat)heightForPost:(VKPost *)post width:(CGFloat)width expanded:(BOOL)expanded {
    return [self layoutForPost:post width:width expanded:expanded].total;
}

#pragma mark - Сборка

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self == nil) return nil;

    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.contentView.backgroundColor = [VKTheme feedBackground];

    _classic = [VKTheme skeuomorphic];

    _rowViews = [NSMutableArray array];
    _rowAttachments = [NSMutableArray array];

    // Белая карточка на сером фоне — так лента выглядит во ВКонтакте
    // с первых версий. В макете Figma фон и карточка одного почти белого
    // цвета, а записи разделяет панель шапки.
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.backgroundColor = _classic ? [VKTheme feedBackground] : [UIColor whiteColor];
    card.tag = 1;
    [self.contentView addSubview:card];

    if (_classic) {
        // Панель шапки нажимается целиком — стрелка справа обещает
        // переход, и ведёт он туда же, куда аватар: к автору.
        _header = [[UIImageView alloc] initWithImage:[VKTheme classicPanel]];
        _header.userInteractionEnabled = YES;
        [card addSubview:_header];

        UITapGestureRecognizer *headerTap = [[UITapGestureRecognizer alloc]
                                             initWithTarget:self action:@selector(authorTapped)];
        [_header addGestureRecognizer:headerTap];

        _chevron = [[UIImageView alloc] initWithImage:
                    [VKIcons iconNamed:@"chevron" size:16.0 color:VKPostColor(0x7D7D7D)]];
        [card addSubview:_chevron];
    }

    _avatar = [[UIImageView alloc] initWithFrame:CGRectZero];
    _avatar.contentMode = UIViewContentModeScaleAspectFill;
    _avatar.clipsToBounds = YES;
    // В макете аватар не круглый, а квадрат со скруглением в 8 точек —
    // как значки приложений iOS 6.
    _avatar.layer.cornerRadius = _classic ? 8.0 : VKPostAvatar / 2.0;
    _avatar.userInteractionEnabled = YES;
    [card addSubview:_avatar];

    UITapGestureRecognizer *authorTap = [[UITapGestureRecognizer alloc]
                                         initWithTarget:self action:@selector(authorTapped)];
    [_avatar addGestureRecognizer:authorTap];

    _author = [[UILabel alloc] initWithFrame:CGRectZero];
    _author.backgroundColor = [UIColor clearColor];
    _author.font = [UIFont boldSystemFontOfSize:15.0];
    _author.textColor = [VKTheme linkText];
    [card addSubview:_author];

    _date = [[UILabel alloc] initWithFrame:CGRectZero];
    _date.backgroundColor = [UIColor clearColor];
    _date.font = [VKTheme smallFont];
    _date.textColor = [VKTheme secondaryText];
    [card addSubview:_date];

    if (_classic) {
        // Из макета: имя — Helvetica Neue жирная 15, #3C6AA9, с тенью
        // вниз; время — 12, #8C8C8C.
        _author.font = [VKTheme classicFontOfSize:15.0 weight:2];
        _author.textColor = VKPostColor(0x3C6AA9);
        _author.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.12];
        _author.shadowOffset = CGSizeMake(0, 1.0);

        _date.font = [VKTheme classicFontOfSize:12.0 weight:0];
        _date.textColor = VKPostColor(0x8C8C8C);
        _date.shadowColor = [UIColor colorWithWhite:1.0 alpha:0.8];
        _date.shadowOffset = CGSizeMake(0, 1.0);
    }

    _repost = [[UILabel alloc] initWithFrame:CGRectZero];
    _repost.backgroundColor = [UIColor clearColor];
    _repost.font = [UIFont boldSystemFontOfSize:13.0];
    _repost.textColor = [VKTheme secondaryText];
    [card addSubview:_repost];

    // Текст записи рисуется своим видом, а не UILabel: в нём ссылки
    // выделены и нажимаются (см. VKLinkedTextView.h).
    _text = [[VKLinkedTextView alloc] initWithFrame:CGRectZero];

    __weak VKPostCell *weakSelf = self;

    _text.onLink = ^(NSString *address) {
        VKPostCell *cell = weakSelf;
        if (cell.onLink != nil) cell.onLink(address);
    };

    // Нажатие мимо ссылки разворачивает запись — так было и раньше,
    // когда весь текст был одной надписью.
    _text.onText = ^{
        VKPostCell *cell = weakSelf;
        if (cell.onExpand != nil) cell.onExpand();
    };
    [card addSubview:_text];

    _expand = [[UILabel alloc] initWithFrame:CGRectZero];
    _expand.backgroundColor = [UIColor clearColor];
    _expand.font = VKPostFont();
    _expand.textColor = [VKTheme linkText];
    _expand.text = @"Показать полностью…";
    _expand.userInteractionEnabled = YES;
    _expand.hidden = YES;
    [card addSubview:_expand];

    UITapGestureRecognizer *expandTap = [[UITapGestureRecognizer alloc]
                                         initWithTarget:self action:@selector(expandTapped)];
    [_expand addGestureRecognizer:expandTap];

    _picture = [[UIImageView alloc] initWithFrame:CGRectZero];
    _picture.contentMode = UIViewContentModeScaleAspectFill;
    _picture.clipsToBounds = YES;
    _picture.backgroundColor = [VKTheme pageBackground];
    _picture.userInteractionEnabled = YES;
    [card addSubview:_picture];

    UITapGestureRecognizer *photoTap = [[UITapGestureRecognizer alloc]
                                        initWithTarget:self action:@selector(photoTapped)];
    [_picture addGestureRecognizer:photoTap];

    _pictureBadge = [[UILabel alloc] initWithFrame:CGRectZero];
    _pictureBadge.font = [UIFont boldSystemFontOfSize:14.0];
    _pictureBadge.textColor = [UIColor whiteColor];
    _pictureBadge.textAlignment = NSTextAlignmentCenter;
    _pictureBadge.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.5];
    _pictureBadge.layer.cornerRadius = 4.0;
    _pictureBadge.clipsToBounds = YES;
    _pictureBadge.hidden = YES;
    [_picture addSubview:_pictureBadge];

    // Слой кладётся на саму картинку, а не рядом: тогда он живёт в её
    // координатах и не может от неё отъехать.
    _videoOverlay = [[VKVideoOverlayView alloc] initWithFrame:CGRectZero];
    _videoOverlay.hidden = YES;
    [_picture addSubview:_videoOverlay];

    _actions = [[UIView alloc] initWithFrame:CGRectZero];
    [card addSubview:_actions];

    _commentButton = [self buildActionButtonWithIcon:@"comment"];
    [_commentButton addTarget:self action:@selector(commentsTapped)
             forControlEvents:UIControlEventTouchUpInside];
    _repostButton = [self buildActionButtonWithIcon:@"repost"];
    _likeButton = [self buildActionButtonWithIcon:@"like"];
    [_likeButton addTarget:self action:@selector(likeTapped)
          forControlEvents:UIControlEventTouchUpInside];

    _views = [[UILabel alloc] initWithFrame:CGRectZero];
    _views.backgroundColor = [UIColor clearColor];
    _views.font = [VKTheme smallFont];
    _views.textColor = [VKTheme secondaryText];
    _views.textAlignment = NSTextAlignmentRight;
    [_actions addSubview:_views];

    // В духе iOS 6 просмотров под записью нет — как и в клиенте ВКонтакте
    // тех лет: между маленькими плашками число только мешало.
    _views.hidden = _classic;

    return self;
}

/// Размер значка на кнопке под записью: у маленьких плашек iOS 6 — 14.
- (CGFloat)actionIconSize {
    return _classic ? 14.0 : 18.0;
}

/// Серый значков и чисел на кнопках макета.
static UIColor *VKClassicActionColor(void) {
    return VKPostColor(0x908C8C);
}

/**
 * Кнопка под записью — светлая плашка со значком и числом.
 *
 * Так они выглядели в клиенте ВКонтакте тех лет, и дело не только
 * в узнаваемости: значок без подложки на белом читается как картинка,
 * а не как кнопка, и по нему не попадают — особенно по «нравится»,
 * которое от нажатия ещё и меняет цвет.
 */
- (UIButton *)buildActionButtonWithIcon:(NSString *)name {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

    [button setImage:[VKIcons iconNamed:name size:18.0 color:[VKTheme secondaryText]]
            forState:UIControlStateNormal];
    [button setTitleColor:[VKTheme secondaryText] forState:UIControlStateNormal];
    button.titleLabel.font = [VKTheme smallFont];
    button.titleEdgeInsets = UIEdgeInsetsMake(0, 5, 0, 0);
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 9, 0, 9);

    if (_classic) {
        // Маленькая светлая плашка: значок 14 и жирное число 12 цвета
        // #908C8C из макета, вдавленные белой тенью.
        [button setImage:[VKIcons iconNamed:name size:[self actionIconSize] color:VKClassicActionColor()]
                forState:UIControlStateNormal];
        [button setTitleColor:VKClassicActionColor() forState:UIControlStateNormal];
        button.titleLabel.font = [VKTheme classicFontOfSize:12.0 weight:2];
        button.titleLabel.shadowOffset = CGSizeMake(0, 1.0);
        [button setTitleShadowColor:[UIColor colorWithWhite:1.0 alpha:0.8]
                           forState:UIControlStateNormal];
        button.titleEdgeInsets = UIEdgeInsetsMake(0, 4, 0, 0);
        button.contentEdgeInsets = UIEdgeInsetsMake(0, 7, 1, 7);

        [self paintActionButton:button active:NO];
    } else {
        button.backgroundColor = [VKTheme pageBackground];
        button.layer.cornerRadius = 4.0;
        button.layer.borderWidth = 1.0;
        button.layer.borderColor = [VKTheme separator].CGColor;
    }

    [_actions addSubview:button];
    return button;
}

/// Подложка кнопки под записью по макету: светлая, а у отмеченного
/// «нравится» — синяя.
- (void)paintActionButton:(UIButton *)button active:(BOOL)active {
    button.backgroundColor = [UIColor clearColor];
    button.layer.borderWidth = 0.0;

    [button setBackgroundImage:[VKTheme classicButtonActive:active pressed:NO]
                      forState:UIControlStateNormal];
    [button setBackgroundImage:[VKTheme classicButtonActive:active pressed:YES]
                      forState:UIControlStateHighlighted];
}

/// Ширина плашки: значок, отступы и число, если оно есть. Одинаковая
/// ширина у всех трёх выглядела бы ровнее, но «1,2 тыс.» в неё не влезает.
/// У маленьких плашек iOS 6 отступы уже, но совсем узкой плашка
/// без числа не бывает — по ней надо попадать пальцем.
static CGFloat VKPostActionWidth(UIButton *button, BOOL classic) {
    CGFloat icon = classic ? 14.0 : 18.0;
    CGFloat sides = classic ? 14.0 : 18.0;
    CGFloat gap = classic ? 4.0 : 5.0;

    CGFloat width = icon + sides;

    NSString *title = [button titleForState:UIControlStateNormal];
    if (title.length > 0) {
        CGSize size = [title sizeWithFont:button.titleLabel.font];
        width += ceilf(size.width) + gap;
    }

    return classic ? MAX(width, 34.0) : width;
}

#pragma mark - Нажатия

- (void)authorTapped  { if (self.onAuthor) self.onAuthor(); }
- (void)expandTapped  { if (self.onExpand) self.onExpand(); }
- (void)likeTapped    { if (self.onLike) self.onLike(); }
- (void)commentsTapped { if (self.onComments) self.onComments(); }

- (void)photoTapped {
    if (self.onPhoto) self.onPhoto(0);
}

#pragma mark - Наполнение

- (void)fillWithPost:(VKPost *)post expanded:(BOOL)expanded {
    _post = post;
    _expanded = expanded;

    for (UIView *row in _rowViews) [row removeFromSuperview];
    [_rowViews removeAllObjects];
    [_rowAttachments removeAllObjects];

    _author.text = post.authorName;
    _date.text = VKFormatAgo(post.date);

    [VKImageLoader loadURL:post.authorPhoto
                 intoImage:_avatar
               placeholder:(post.author.isCommunity ? [VKTheme communityPlaceholder]
                                                    : [VKTheme avatarPlaceholder])];

    if (post.repostAuthorName.length > 0) {
        _repost.hidden = NO;
        _repost.text = [NSString stringWithFormat:@"⤷ %@", post.repostAuthorName];
    } else {
        _repost.hidden = YES;
    }

    NSString *text = post.text.length > 0 ? post.text : post.repostText;
    [_text setText:text font:VKPostFont()
             color:(_classic ? [UIColor blackColor] : [VKTheme primaryText])];
    _textLength = text.length;

    [self fillActions];
    [self fillAttachments];

    [self setNeedsLayout];
}

- (void)fillActions {
    [_commentButton setTitle:(_post.comments > 0 ? VKFormatCount(_post.comments) : @"")
                    forState:UIControlStateNormal];
    [_repostButton setTitle:(_post.reposts > 0 ? VKFormatCount(_post.reposts) : @"")
                   forState:UIControlStateNormal];
    [_likeButton setTitle:(_post.likes > 0 ? VKFormatCount(_post.likes) : @"")
                 forState:UIControlStateNormal];

    // Отметка «нравится» окрашивает и значок, и число — так видно,
    // что она стоит, даже когда число не изменилось.
    // Цвет «нравится» задаётся и плашке: красный значок на серой плашке
    // выглядит как ошибка, а не как отметка.
    UIColor *likeColor = _post.liked ? [UIColor colorWithRed:0.9 green:0.25 blue:0.25 alpha:1.0]
                                     : [VKTheme secondaryText];

    if (_classic) {
        // В макете отметка — синяя плашка с белыми сердцем и числом,
        // тень у них уже тёмная и сверху: на тёмном так читается вдавленное.
        [self paintActionButton:_likeButton active:_post.liked];

        likeColor = _post.liked ? [UIColor whiteColor] : VKClassicActionColor();

        [_likeButton setTitleShadowColor:(_post.liked ? [UIColor colorWithWhite:0.0 alpha:0.3]
                                                      : [UIColor colorWithWhite:1.0 alpha:0.8])
                                forState:UIControlStateNormal];
        _likeButton.titleLabel.shadowOffset = CGSizeMake(0, _post.liked ? -1.0 : 1.0);
    } else {
        _likeButton.layer.borderColor = (_post.liked
            ? [UIColor colorWithRed:0.9 green:0.6 blue:0.6 alpha:1.0]
            : [VKTheme separator]).CGColor;
    }

    [_likeButton setImage:[VKIcons iconNamed:@"like" size:[self actionIconSize] color:likeColor]
                 forState:UIControlStateNormal];
    [_likeButton setTitleColor:likeColor forState:UIControlStateNormal];

    _views.text = _post.views > 0
        ? [NSString stringWithFormat:@"%@ %@", VKFormatCount(_post.views),
           VKPlural(_post.views, @"просмотр", @"просмотра", @"просмотров")]
        : @"";
}

/// Нажали на строку вложения. Какую именно — узнаём по месту строки
/// в списке: порядок _rowViews и _rowAttachments совпадает по построению.
- (void)rowTapped:(UITapGestureRecognizer *)tap {
    if (self.onAttachment == nil) return;

    NSUInteger index = [_rowViews indexOfObject:tap.view];
    if (index == NSNotFound || index >= _rowAttachments.count) return;

    self.onAttachment([_rowAttachments objectAtIndex:index]);
}

- (void)fillAttachments {
    NSArray *attachments = _post.attachments.count > 0 ? _post.attachments : _post.repostAttachments;

    _picture.hidden = YES;
    _videoOverlay.hidden = YES;
    _picture.image = nil;
    _pictureBadge.hidden = YES;

    NSInteger photoCount = 0;
    for (NSUInteger i = 0; i < attachments.count; i++) {
        VKAttachment *attachment = [attachments objectAtIndex:i];
        if (attachment.type == VKAttachmentTypePhoto) photoCount++;
    }

    for (NSUInteger i = 0; i < attachments.count; i++) {
        VKAttachment *attachment = [attachments objectAtIndex:i];

        BOOL picture = [attachment showsAsPicture];

        if (picture && _picture.hidden) {
            _picture.hidden = NO;
            [VKImageLoader loadURL:attachment.previewURL intoImage:_picture placeholder:nil];

            // Остальные снимки не рисуются, но и не прячутся молча: число
            // в углу говорит, сколько их там ещё.
            if (photoCount > 1) {
                _pictureBadge.hidden = NO;
                _pictureBadge.text = [NSString stringWithFormat:@"+%ld", (long)(photoCount - 1)];
            }

            if ([attachment showsAsVideoFrame]) {
                _videoOverlay.hidden = NO;
                [_videoOverlay setTitle:attachment.title duration:attachment.duration];
            } else if (attachment.type != VKAttachmentTypePhoto
                       && attachment.type != VKAttachmentTypeGraffiti
                       && attachment.type != VKAttachmentTypeSticker) {
                [_rowViews addObject:[self buildRowForAttachment:attachment]];
            }
            continue;
        }

        // Прочие фотографии — только числом в углу первой (см. расчёт высоты).
        if (attachment.type == VKAttachmentTypePhoto) continue;

        [_rowViews addObject:[self buildRowForAttachment:attachment]];
    }
}

- (UIView *)buildRowForAttachment:(VKAttachment *)attachment {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];

    // Вложение запоминается рядом со своей строкой: по нажатию нужно знать,
    // какую именно песню просят, а у представления для этого нет места,
    // кроме тега — и тег здесь уже занят подписями.
    [_rowAttachments addObject:attachment];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(rowTapped:)];
    row.userInteractionEnabled = YES;
    [row addGestureRecognizer:tap];

    NSString *iconName = @"doc";
    switch (attachment.type) {
        case VKAttachmentTypeAudio: iconName = @"note"; break;
        case VKAttachmentTypeVideo: iconName = @"play"; break;
        case VKAttachmentTypeLink:  iconName = @"news"; break;
        case VKAttachmentTypePoll:  iconName = @"check"; break;
        default: break;
    }

    UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 8, 28, 28)];
    icon.image = [VKIcons iconNamed:iconName size:24.0 color:[VKTheme blue]];
    icon.contentMode = UIViewContentModeCenter;
    [row addSubview:icon];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
    title.font = [UIFont boldSystemFontOfSize:14.0];
    title.textColor = [VKTheme primaryText];
    title.text = attachment.title.length > 0 ? attachment.title : [attachment summary];
    title.tag = 101;
    [row addSubview:title];

    UILabel *subtitle = [[UILabel alloc] initWithFrame:CGRectZero];
    subtitle.font = [VKTheme smallFont];
    subtitle.textColor = [VKTheme secondaryText];
    subtitle.text = attachment.subtitle;
    subtitle.tag = 102;
    [row addSubview:subtitle];

    UIView *card = [self.contentView viewWithTag:1];
    [card addSubview:row];

    return row;
}

#pragma mark - Раскладка

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.contentView.bounds.size.width;
    VKPostLayout layout = [[self class] layoutForPost:_post width:width expanded:_expanded];

    VKPostMetrics metrics = VKMetrics();
    CGFloat padding = metrics.padding;

    UIView *card = [self.contentView viewWithTag:1];
    card.frame = CGRectMake(0, 0, width, layout.total - metrics.gap);

    CGFloat inner = width - padding * 2;
    CGFloat y = 10.0;

    _avatar.frame = CGRectMake(padding, y, metrics.avatar, metrics.avatar);

    if (_classic) {
        // Размеры из макета: имя на 10 точках, время на 38, слева
        // от них 62 — аватар и отступ. Справа место под стрелку.
        _header.frame = CGRectMake(0, 0, width, VKClassicPanel + [VKTheme classicPanelShadow]);
        _chevron.frame = CGRectMake(width - padding - 16.0, (VKClassicPanel - 16.0) / 2.0, 16.0, 16.0);

        CGFloat textLeft = padding * 2 + metrics.avatar - 5.0;
        CGFloat textWidth = width - textLeft - padding - 22.0;

        _author.frame = CGRectMake(textLeft, 10.0, textWidth, 19);
        _date.frame = CGRectMake(textLeft, 37.0, textWidth, 16);
    } else {
        CGFloat textLeft = padding * 2 + metrics.avatar;
        _author.frame = CGRectMake(textLeft, y + 2, width - textLeft - padding, 20);
        _date.frame = CGRectMake(textLeft, y + 23, width - textLeft - padding, 16);
    }

    y = metrics.header;

    if (!_repost.hidden) {
        _repost.frame = CGRectMake(padding, y, inner, 18);
        y += layout.repostHeight;
    }

    if (_textLength > 0) {
        _text.frame = CGRectMake(padding, y, inner, layout.textHeight);
        y += layout.textHeight + 6.0;

        _expand.hidden = !layout.truncated;
        if (layout.truncated) {
            _expand.frame = CGRectMake(padding, y - 4, inner, VKPostExpandHeight);
            y += VKPostExpandHeight;
        }
    } else {
        _expand.hidden = YES;
    }

    if (!_picture.hidden) {
        _picture.frame = CGRectMake(0, y, width, layout.imageHeight);
        _videoOverlay.frame = _picture.bounds;
        _pictureBadge.frame = CGRectMake(width - 54, layout.imageHeight - 32, 44, 22);
        y += layout.imageHeight + 6.0;
    }

    for (NSUInteger i = 0; i < _rowViews.count; i++) {
        UIView *row = [_rowViews objectAtIndex:i];
        row.frame = CGRectMake(padding, y, inner, VKPostRowHeight);

        UILabel *title = (UILabel *)[row viewWithTag:101];
        UILabel *subtitle = (UILabel *)[row viewWithTag:102];

        title.frame = CGRectMake(34, 6, inner - 34, 18);
        subtitle.frame = CGRectMake(34, 24, inner - 34, 14);

        y += VKPostRowHeight;
    }

    _actions.frame = CGRectMake(0, y, width, metrics.actions);

    // Комментарии слева, «поделиться» и «нравится» — справа: так они
    // стоят в самом ВКонтакте, и правая пара оказывается под большим
    // пальцем, которым по ним и попадают.
    CGFloat height = _classic ? 22.0 : 30.0;
    CGFloat top = _classic ? 2.0 : (metrics.actions - height) / 2.0;
    CGFloat spacing = _classic ? 7.0 : 8.0;

    CGFloat commentWidth = VKPostActionWidth(_commentButton, _classic);
    CGFloat repostWidth = VKPostActionWidth(_repostButton, _classic);
    CGFloat likeWidth = VKPostActionWidth(_likeButton, _classic);

    _commentButton.frame = CGRectMake(padding, top, commentWidth, height);

    CGFloat right = width - padding;
    _likeButton.frame = CGRectMake(right - likeWidth, top, likeWidth, height);
    _repostButton.frame = CGRectMake(right - likeWidth - spacing - repostWidth,
                                     top, repostWidth, height);

    if (_classic) return;

    // Число просмотров живёт между левой плашкой и правой парой; когда
    // места мало, оно просто не помещается и обрезается — потеря невелика.
    CGFloat between = _repostButton.frame.origin.x
                      - (padding + commentWidth) - 16.0;

    _views.frame = CGRectMake(padding + commentWidth + 8.0, top + 7.0,
                              MAX(between, 0.0), 18);
}

@end
