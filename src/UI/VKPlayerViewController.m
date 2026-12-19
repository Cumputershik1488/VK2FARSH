//
//  VKPlayerViewController.m
//

#import "VKPlayerViewController.h"
#import <MediaPlayer/MediaPlayer.h>
#import "VKAudioPlayer.h"
#import "VKAttachment.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKImageLoader.h"
#import "VKCovers.h"
#import "VKFormat.h"
#import "VKMediaCache.h"
#import "VKDownloader.h"

/// Оформление взято у нашего же клиента под Windows Phone 8.1 (страница
/// VKClient.Audio/Views/audioplayer.xaml): светло-серый фон, исполнитель
/// крупно приглушённо-синим, название под ним тоньше и светлее, ряд
/// переключателей, большая обложка, а управление — внизу, под полосой
/// времени. Цвета оттуда же, из App.xaml.
///
/// В духе iOS 6 страница другая — по макету Figma (VKTheme, «Макет Figma»),
/// и он повторяет плеер iPod тех лет: сверху светлая панель с песней,
/// временем и переключателями, посередине обложка на своей же размытой
/// копии, снизу панель с кнопками в лунках и громкостью.
static const CGFloat VKPlayerToggle = 44.0;

static const CGFloat VKClassicTop = 92.0;       // верхняя панель макета
static const CGFloat VKClassicBottom = 96.0;    // нижняя

static UIColor *VKPlayerColor(int hex) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0
                           green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0
                           alpha:1.0];
}

/// Серый значков на кнопках макета.
static UIColor *VKClassicGlyph(void) {
    return VKPlayerColor(0x666B72);
}

/**
 * Размытая обложка — фон под обложкой в макете.
 *
 * Размывается сама, при установке картинки: VKCovers кладёт в неё обложку
 * так же, как в обычный вид, и знать о размытии ему незачем. Способ самый
 * дешёвый и есть на iOS 5: картинка ужимается до 24 точек, а растягивает
 * её обратно уже UIImageView — с плавным переходом между точками. Фильтров
 * размытия (Core Image) на iOS 5 нет вовсе.
 */
@interface VKBlurredImageView : UIImageView
@end

@implementation VKBlurredImageView

- (void)setImage:(UIImage *)image {
    if (image == nil) {
        [super setImage:nil];
        return;
    }

    CGFloat side = 24.0;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), YES, 1.0);
    CGContextSetInterpolationQuality(UIGraphicsGetCurrentContext(), kCGInterpolationHigh);
    [image drawInRect:CGRectMake(0, 0, side, side)];
    UIImage *small = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    [super setImage:small];
}

@end

@implementation VKPlayerViewController {
    UILabel *_artist;
    UILabel *_title;

    UIButton *_shuffle;
    UIButton *_repeat;

    UIImageView *_cover;
    UIImageView *_coverGlyph;

    UISlider *_slider;
    UILabel *_elapsed;
    UILabel *_left;

    UIButton *_previous;
    UIButton *_toggle;
    UIButton *_next;
    UIActivityIndicatorView *_spinner;

    // Только в макете Figma.
    BOOL _classic;
    UILabel *_headline;
    UILabel *_subline;
    UIImageView *_topPanel;
    UIImageView *_bottomPanel;
    VKBlurredImageView *_backdrop;
    UIView *_haze;
    UIButton *_saveButton;
    UIActivityIndicatorView *_saveSpinner;
    UIButton *_shareButton;
    MPVolumeView *_volume;

    BOOL _dragging;
    BOOL _saving;
    NSInteger _saveShown;     // что нарисовано в углу сейчас
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Сейчас играет";
    self.view.backgroundColor = [VKTheme playerBackground];

    _classic = [VKTheme skeuomorphic];

    if (_classic) {
        [self buildClassic];
    } else {
        [self buildFlat];
    }

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                UIActivityIndicatorViewStyleGray];
    [self.view addSubview:_spinner];

    [self updateSaveButton];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refresh)
                                                 name:VKAudioPlayerChangedNotification
                                               object:nil];

    [self refresh];
}

- (void)buildFlat {
    // Исполнитель важнее названия: по нему узнают песню с одного взгляда,
    // поэтому он крупнее и темнее — так же, как на странице плеера
    // в клиенте для Windows Phone.
    _artist = [[UILabel alloc] initWithFrame:CGRectZero];
    _artist.font = [UIFont boldSystemFontOfSize:24.0];
    _artist.textColor = [VKTheme playerPrimaryText];
    _artist.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_artist];

    _title = [[UILabel alloc] initWithFrame:CGRectZero];
    _title.font = [UIFont systemFontOfSize:18.0];
    _title.textColor = [VKTheme playerSecondaryText];
    _title.backgroundColor = [UIColor clearColor];
    _title.numberOfLines = 2;
    [self.view addSubview:_title];

    _shuffle = [self toggleWithAction:@selector(toggleShuffle)];
    _repeat = [self toggleWithAction:@selector(toggleRepeat)];

    [self buildCover];
    [self buildSlider];

    _elapsed = [self timeLabelWithFont:[VKTheme smallFont] color:[VKTheme playerPrimaryText]];
    _left = [self timeLabelWithFont:[VKTheme smallFont] color:[VKTheme playerPrimaryText]];
    _left.textAlignment = NSTextAlignmentRight;

    _previous = [self transportWithIcon:@"player_previous" action:@selector(rewind)];
    _toggle = [self transportWithIcon:@"player_pause" action:@selector(toggle)];
    _next = [self transportWithIcon:@"player_next" action:@selector(skip)];
}

/**
 * Страница по макету. Порядок добавления — порядок слоёв: сначала
 * размытый фон, потом обложка, и уже поверх — панели, чтобы их тени
 * ложились на фон, а не под него.
 */
- (void)buildClassic {
    _backdrop = [[VKBlurredImageView alloc] initWithFrame:CGRectZero];
    _backdrop.contentMode = UIViewContentModeScaleAspectFill;
    _backdrop.clipsToBounds = YES;
    _backdrop.backgroundColor = VKPlayerColor(0xB9BEC6);
    [self.view addSubview:_backdrop];

    // Лёгкая дымка поверх размытия: в макете фон светлее самой обложки,
    // и обложка на нём выделяется.
    _haze = [[UIView alloc] initWithFrame:CGRectZero];
    _haze.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.3];
    [self.view addSubview:_haze];

    [self buildCover];
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.clipsToBounds = YES;
    _cover.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
    _cover.layer.borderWidth = 1.0;

    _topPanel = [[UIImageView alloc] initWithImage:[VKTheme classicPanel]];
    [self.view addSubview:_topPanel];

    _bottomPanel = [[UIImageView alloc] initWithImage:[VKTheme classicPanel]];
    [self.view addSubview:_bottomPanel];

    // Из макета: песня — Helvetica Neue жирная 18, #3B3B3B; под ней
    // альбом заглавными — средняя 12, #898989.
    _headline = [[UILabel alloc] initWithFrame:CGRectZero];
    _headline.font = [VKTheme classicFontOfSize:18.0 weight:2];
    _headline.textColor = VKPlayerColor(0x3B3B3B);
    _headline.textAlignment = NSTextAlignmentCenter;
    _headline.adjustsFontSizeToFitWidth = YES;
    [self.view addSubview:_headline];

    _subline = [[UILabel alloc] initWithFrame:CGRectZero];
    _subline.font = [VKTheme classicFontOfSize:12.0 weight:1];
    _subline.textColor = VKPlayerColor(0x898989);
    _subline.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:_subline];

    for (UILabel *label in [NSArray arrayWithObjects:_headline, _subline, nil]) {
        label.backgroundColor = [UIColor clearColor];
        label.shadowColor = [UIColor colorWithWhite:1.0 alpha:0.8];
        label.shadowOffset = CGSizeMake(0, 1.0);
    }

    [self buildSlider];

    UIFont *small = [VKTheme classicFontOfSize:10.0 weight:0];
    _elapsed = [self timeLabelWithFont:small color:VKPlayerColor(0x55595F)];
    _elapsed.textAlignment = NSTextAlignmentRight;
    _left = [self timeLabelWithFont:small color:VKPlayerColor(0x55595F)];

    _shuffle = [self toggleWithAction:@selector(toggleShuffle)];
    _repeat = [self toggleWithAction:@selector(toggleRepeat)];

    _previous = [self wellButtonWithIcon:@"classic_rewind" side:39.0 round:YES action:@selector(rewind)];
    _toggle = [self wellButtonWithIcon:@"classic_pause" side:46.0 round:YES action:@selector(toggle)];
    _next = [self wellButtonWithIcon:@"classic_forward" side:39.0 round:YES action:@selector(skip)];

    // Скачивание переезжает с полосы заголовка в левую квадратную кнопку:
    // в макете она там и нарисована, со стрелкой в лоток.
    _saveButton = [self wellButtonWithIcon:@"classic_download" side:34.0 round:NO action:@selector(save)];
    _saveSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                    UIActivityIndicatorViewStyleGray];
    _saveSpinner.hidesWhenStopped = YES;
    [_saveButton addSubview:_saveSpinner];

    _shareButton = [self wellButtonWithIcon:@"classic_share" side:34.0 round:NO action:@selector(share)];

    // Внизу в макете — громкость, как у iPod в iOS 6. Системная: только
    // она двигает настоящую громкость, а не громкость одного проигрывателя.
    _volume = [[MPVolumeView alloc] initWithFrame:CGRectZero];
    _volume.showsRouteButton = NO;

    if ([_volume respondsToSelector:@selector(setMinimumVolumeSliderImage:forState:)]) {
        [_volume setMinimumVolumeSliderImage:[VKTheme classicTrackFilled:YES] forState:UIControlStateNormal];
        [_volume setMaximumVolumeSliderImage:[VKTheme classicTrackFilled:NO] forState:UIControlStateNormal];
        [_volume setVolumeThumbImage:[VKTheme classicThumb] forState:UIControlStateNormal];
    }
    [self.view addSubview:_volume];
}

- (void)buildCover {
    _cover = [[UIImageView alloc] initWithFrame:CGRectZero];
    _cover.contentMode = UIViewContentModeScaleAspectFit;
    _cover.backgroundColor = [VKTheme playerArtworkBackground];
    [self.view addSubview:_cover];

    // Пока обложки нет, на её месте нота — а не пустой серый квадрат,
    // от которого кажется, что картинка не загрузилась.
    _coverGlyph = [[UIImageView alloc] initWithFrame:CGRectZero];
    _coverGlyph.contentMode = UIViewContentModeCenter;
    [self.view addSubview:_coverGlyph];
}

- (void)buildSlider {
    _slider = [[UISlider alloc] initWithFrame:CGRectZero];
    _slider.minimumValue = 0.0;
    _slider.maximumValue = 1.0;

    if (_classic) {
        // Дорожка и бегунок — те же, что у громкости: картинки для
        // ползунка принимаются с iOS 5, как раз с нашей нижней границы.
        [_slider setMinimumTrackImage:[VKTheme classicTrackFilled:YES] forState:UIControlStateNormal];
        [_slider setMaximumTrackImage:[VKTheme classicTrackFilled:NO] forState:UIControlStateNormal];
        [_slider setThumbImage:[VKTheme classicThumb] forState:UIControlStateNormal];
    } else if ([_slider respondsToSelector:@selector(setMinimumTrackTintColor:)]) {
        // Цвета полосы задаются только на iOS 5 и новее по-разному: свойства
        // появились в 5.0, но на 5.х они называются так же, так что проверка
        // на отклик надёжнее сравнения версий.
        _slider.minimumTrackTintColor = [VKTheme blue];
        _slider.maximumTrackTintColor = [VKTheme playerSliderTrack];
    }

    // Пока палец на ползунке, время не подтягивается плеером: иначе
    // ползунок дёргается и уезжает из-под пальца.
    [_slider addTarget:self action:@selector(startDragging)
      forControlEvents:UIControlEventTouchDown];
    [_slider addTarget:self action:@selector(finishDragging)
      forControlEvents:UIControlEventTouchUpInside];
    [_slider addTarget:self action:@selector(finishDragging)
      forControlEvents:UIControlEventTouchUpOutside];
    [self.view addSubview:_slider];
}

- (UILabel *)timeLabelWithFont:(UIFont *)font color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.font = font;
    label.textColor = color;
    label.backgroundColor = [UIColor clearColor];
    [self.view addSubview:label];
    return label;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

/// Переключатель: значок 22 точки в области нажатия вдвое больше.
- (UIButton *)toggleWithAction:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];

    return button;
}

- (UIButton *)transportWithIcon:(NSString *)name action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

    [button setImage:[VKIcons iconNamed:name size:34.0 color:[VKTheme playerPrimaryText]]
            forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];

    return button;
}

/// Кнопка макета в лунке: круглая (перемотка, пауза) или квадратная
/// (скачать, поделиться).
- (UIButton *)wellButtonWithIcon:(NSString *)name side:(CGFloat)side round:(BOOL)round action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(0, 0, side, side);

    UIImage *normal = round ? [VKTheme classicRoundButtonSide:side pressed:NO]
                            : [VKTheme classicSquareButtonSide:side pressed:NO];
    UIImage *pressed = round ? [VKTheme classicRoundButtonSide:side pressed:YES]
                             : [VKTheme classicSquareButtonSide:side pressed:YES];

    [button setBackgroundImage:normal forState:UIControlStateNormal];
    [button setBackgroundImage:pressed forState:UIControlStateHighlighted];
    [self paintWell:button icon:name];

    // Лунка шире самой кнопки: значок ставится по центру выпуклой части,
    // а она на точку выше середины — снизу под ней тень.
    button.imageEdgeInsets = UIEdgeInsetsMake(0, 0, 1.0, 0);

    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];

    return button;
}

- (void)paintWell:(UIButton *)button icon:(NSString *)name {
    CGFloat size = [name isEqualToString:@"classic_pause"] || [name isEqualToString:@"classic_play"]
        ? 20.0 : 18.0;

    [button setImage:[VKIcons iconNamed:name size:size color:VKClassicGlyph()]
            forState:UIControlStateNormal];
}

#pragma mark - Раскладка

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    if (_classic) {
        [self layoutClassic];
        return;
    }

    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    CGFloat top = [VKTheme topInsetForViewController:self];

    CGFloat y = top + 18.0;

    _artist.frame = CGRectMake(20, y, width - 40, 30);
    y += 30;

    _title.frame = CGRectMake(20, y, width - 40, 44);
    y += 48;

    // Переключатели стоят в ряд слева, как в том же плеере: они редкие
    // гости, и занимать середину им незачем.
    _shuffle.frame = CGRectMake(14, y, VKPlayerToggle, VKPlayerToggle);
    _repeat.frame = CGRectMake(14 + VKPlayerToggle, y, VKPlayerToggle, VKPlayerToggle);
    y += VKPlayerToggle + 12.0;

    // Снизу отмерено место под время и управление; всё, что осталось
    // между ними и переключателями, отдаётся обложке — но не больше
    // квадрата по ширине экрана.
    CGFloat bottom = 150.0;
    CGFloat room = height - y - bottom;
    CGFloat side = MIN(width - 40.0, room);

    if (side > 40.0) {
        _cover.frame = CGRectMake((width - side) / 2.0, y, side, side);
        _coverGlyph.frame = _cover.frame;
    } else {
        _cover.frame = CGRectZero;
        _coverGlyph.frame = CGRectZero;
    }

    CGFloat controls = height - bottom + 12.0;

    _elapsed.frame = CGRectMake(20, controls, 60, 14);
    _left.frame = CGRectMake(width - 80, controls, 60, 14);

    _slider.frame = CGRectMake(20, controls + 18.0, width - 40, 24);

    CGFloat middle = width / 2.0;
    CGFloat line = controls + 62.0;

    _toggle.frame = CGRectMake(middle - 32, line, 64, 64);
    _previous.frame = CGRectMake(middle - 130, line + 8, 56, 48);
    _next.frame = CGRectMake(middle + 74, line + 8, 56, 48);

    _spinner.center = CGPointMake(middle, line + 32);
}

/**
 * Раскладка макета. Числа из него: верхняя панель 92 точки — строка
 * песни на 6, альбом на 28, время и ползунок около 50, переключатели
 * под ними; нижняя — 96, кнопки по центру на 35 от её верха (пауза 46,
 * перемотка 39 в 68 точках от середины, квадратные 34 по краям),
 * громкость под ними. Всё, что между панелями, — обложке.
 */
- (void)layoutClassic {
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    CGFloat top = [VKTheme topInsetForViewController:self];
    CGFloat shadow = [VKTheme classicPanelShadow];
    CGFloat middle = floorf(width / 2.0);

    _topPanel.frame = CGRectMake(0, top, width, VKClassicTop + shadow);

    _headline.frame = CGRectMake(44, top + 6.0, width - 88, 22);
    _subline.frame = CGRectMake(44, top + 28.0, width - 88, 15);

    _elapsed.frame = CGRectMake(2, top + 49.0, 38, 12);
    _left.frame = CGRectMake(width - 40, top + 49.0, 38, 12);
    _slider.frame = CGRectMake(44, top + 44.0, width - 88, 22);

    _repeat.frame = CGRectMake(6, top + 64.0, 30, 26);
    _shuffle.frame = CGRectMake(width - 36, top + 64.0, 30, 26);

    CGFloat bar = height - VKClassicBottom;
    _bottomPanel.frame = CGRectMake(0, bar, width, VKClassicBottom + shadow);

    // Обложка — квадрат посередине между панелями, с полями, чтобы
    // вокруг было видно размытый фон.
    CGFloat areaTop = top + VKClassicTop;
    CGFloat area = bar - areaTop;

    _backdrop.frame = CGRectMake(0, areaTop, width, MAX(area, 0.0));
    _haze.frame = _backdrop.frame;

    CGFloat side = floorf(MIN(width - 80.0, area - 24.0));

    if (side > 40.0) {
        _cover.frame = CGRectMake(floorf((width - side) / 2.0),
                                  areaTop + floorf((area - side) / 2.0), side, side);
        _coverGlyph.frame = _cover.frame;
    } else {
        _cover.frame = CGRectZero;
        _coverGlyph.frame = CGRectZero;
    }

    CGFloat line = bar + 35.5;

    _toggle.center = CGPointMake(middle, line);
    _previous.center = CGPointMake(middle - 68.5, line);
    _next.center = CGPointMake(middle + 68.5, line);
    _saveButton.center = CGPointMake(28.0, line);
    _shareButton.center = CGPointMake(width - 28.0, line);

    _saveSpinner.center = CGPointMake(_saveButton.bounds.size.width / 2.0,
                                      _saveButton.bounds.size.height / 2.0 - 0.5);

    _volume.frame = CGRectMake(56, bar + 64.0, width - 112, 23);

    _spinner.center = _toggle.center;
}

#pragma mark - Состояние

- (void)refresh {
    VKAudioPlayer *player = [VKAudioPlayer shared];
    VKAttachment *track = player.current;

    [self paintToggle:_shuffle icon:@"player_shuffle" on:player.shuffle];
    [self paintToggle:_repeat icon:@"player_repeat" on:(player.repeatMode != 0)];

    if (track == nil) {
        _artist.text = @"Ничего не играет";
        _title.text = nil;
        _headline.text = @"Ничего не играет";
        _subline.text = nil;
        _cover.image = nil;
        _backdrop.image = nil;
        _coverGlyph.image = [VKIcons iconNamed:@"note" size:72.0
                                          color:[VKTheme playerArtworkGlyph]];
        _slider.value = 0.0;
        _elapsed.text = nil;
        _left.text = nil;
        return;
    }

    _artist.text = track.subtitle;
    _title.text = track.title;

    // Макет: «Исполнитель - Песня» крупно и альбом под ними. Если песня
    // не из альбома, вторая строка — исполнитель, а крупно одно название:
    // повторять исполнителя дважды незачем.
    if (track.albumTitle.length > 0) {
        _headline.text = track.subtitle.length > 0
            ? [NSString stringWithFormat:@"%@ - %@", track.subtitle, track.title]
            : track.title;
        _subline.text = [track.albumTitle uppercaseString];
    } else {
        _headline.text = track.title;
        _subline.text = [track.subtitle uppercaseString];
    }

    _coverGlyph.image = (track.previewURL.length > 0)
        ? nil : [VKIcons iconNamed:@"note" size:72.0 color:[VKTheme playerArtworkGlyph]];

    [VKCovers loadLargeCoverForTrack:track intoImage:_cover placeholder:nil];
    if (_backdrop != nil) [VKCovers loadLargeCoverForTrack:track intoImage:_backdrop placeholder:nil];

    if (player.loading) {
        [_spinner startAnimating];
        _toggle.hidden = YES;
    } else {
        [_spinner stopAnimating];
        _toggle.hidden = NO;

        if (_classic) {
            [self paintWell:_toggle icon:(player.playing ? @"classic_pause" : @"classic_play")];
        } else {
            [_toggle setImage:[VKIcons iconNamed:(player.playing ? @"player_pause" : @"player_play")
                                            size:34.0
                                           color:[VKTheme playerPrimaryText]]
                     forState:UIControlStateNormal];
        }
    }

    NSTimeInterval duration = player.duration;
    NSTimeInterval position = player.position;

    if (!_dragging) {
        _slider.value = duration > 0 ? (float)(position / duration) : 0.0f;
    }

    [self updateSaveButton];

    _elapsed.text = VKFormatDuration((NSInteger)position);
    _left.text = duration > 0
        ? [@"−" stringByAppendingString:VKFormatDuration((NSInteger)(duration - position))]
        : @"";
}

/// Включённый переключатель — синий, выключенный — того же серо-синего
/// цвета, что и подписи. Так он читается как «есть, но не выбрано»,
/// а не как недоступная кнопка.
- (void)paintToggle:(UIButton *)button icon:(NSString *)name on:(BOOL)on {
    UIColor *off = _classic ? VKClassicGlyph() : [VKTheme playerSecondaryText];
    UIColor *color = on ? [VKTheme blue] : off;

    [button setImage:[VKIcons iconNamed:name size:(_classic ? 18.0 : 22.0) color:color]
            forState:UIControlStateNormal];
}

#pragma mark - Скачивание

/**
 * Кнопка скачивания в углу полосы заголовка.
 *
 * Три состояния, и все три нужны: «Скачать» у обычной записи, колесо
 * на время загрузки и «Скачано» — серым и без нажатия — у той, что уже
 * лежит на устройстве. Последнее не украшение: только по нему и видно,
 * что песня переживёт потерю сети.
 */
- (void)updateSaveButton {
    VKAttachment *track = [VKAudioPlayer shared].current;

    // Кнопка перерисовывается только при смене состояния. Зовут-то этот
    // метод из refresh, то есть по два раза в секунду вместе с временем, —
    // а новая кнопка каждый раз означала бы и мигание, и сорванное
    // нажатие на полпути.
    NSInteger state = 0;

    if (track != nil) {
        if (_saving) state = 2;
        else state = [VKMediaCache hasKind:VKMediaKindAudio attachment:track] ? 3 : 1;
    }

    if (state == _saveShown) return;
    _saveShown = state;

    if (_classic) {
        [self updateClassicSaveButton:state];
        return;
    }

    if (track == nil) {
        self.navigationItem.rightBarButtonItem = nil;
        return;
    }

    if (_saving) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
            initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
        [spinner startAnimating];

        self.navigationItem.rightBarButtonItem =
            [[UIBarButtonItem alloc] initWithCustomView:spinner];
        return;
    }

    BOOL saved = (state == 3);

    UIBarButtonItem *button =
        [[UIBarButtonItem alloc] initWithTitle:(saved ? @"Скачано" : @"Скачать")
                                         style:UIBarButtonItemStyleBordered
                                        target:self
                                        action:@selector(save)];

    button.enabled = !saved;

    self.navigationItem.rightBarButtonItem = button;
}

/// Те же три состояния на квадратной кнопке макета: лоток со стрелкой,
/// колесо и галочка у уже скачанной.
- (void)updateClassicSaveButton:(NSInteger)state {
    _saveButton.enabled = (state == 1);
    _shareButton.enabled = (state != 0);

    if (state == 2) {
        [_saveButton setImage:nil forState:UIControlStateNormal];
        [_saveSpinner startAnimating];
        return;
    }

    [_saveSpinner stopAnimating];

    UIImage *icon = [VKIcons iconNamed:(state == 3 ? @"check" : @"classic_download")
                                  size:18.0
                                 color:(state == 3 ? [VKTheme blue] : VKClassicGlyph())];

    [_saveButton setImage:icon forState:UIControlStateNormal];
    [_saveButton setImage:icon forState:UIControlStateDisabled];
}

- (void)save {
    VKAttachment *track = [VKAudioPlayer shared].current;
    if (track == nil || _saving) return;

    /*
     * Качается не то, что играет, а то же самое заново — и это не лишняя
     * работа.
     *
     * Играет запись потоком: проигрыватель берёт куски по мере надобности
     * и выбрасывает прослушанное. Целого файла нигде нет, собрать его
     * из того, что уже прозвучало, неоткуда, — значит, надо пройти
     * плейлист целиком (см. VKDownloader.h).
     */
    _saving = YES;
    [self updateSaveButton];

    __weak VKPlayerViewController *screen = self;

    [VKDownloader audio:track completion:^(BOOL ok) {
        VKPlayerViewController *player = screen;
        if (player == nil) return;

        player->_saving = NO;
        [player updateSaveButton];

        if (!ok) [player say:@"Не получилось скачать запись"];
    }];
}

/**
 * «Поделиться» в макете — правая квадратная кнопка. Отправлять песню
 * в беседу приложение пока не умеет, а ссылка на неё годится куда
 * угодно: её вставляют в любое сообщение, и ВКонтакте сам покажет песню.
 */
- (void)share {
    VKAttachment *track = [VKAudioPlayer shared].current;
    if (track == nil || track.itemId == 0) return;

    [UIPasteboard generalPasteboard].string =
        [NSString stringWithFormat:@"https://vk.com/audio%lld_%lld", track.ownerId, track.itemId];

    [self say:@"Ссылка на песню скопирована"];
}

- (void)say:(NSString *)text {
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:nil
                                                    message:text
                                                   delegate:nil
                                          cancelButtonTitle:@"Понятно"
                                          otherButtonTitles:nil];
    [alert show];
}

#pragma mark - Кнопки

- (void)toggle { [[VKAudioPlayer shared] togglePause]; }
- (void)skip   { [[VKAudioPlayer shared] next]; }
- (void)rewind { [[VKAudioPlayer shared] previous]; }

- (void)toggleShuffle {
    VKAudioPlayer *player = [VKAudioPlayer shared];
    player.shuffle = !player.shuffle;

    [self refresh];
}

/// Повтор перебирается по кругу: нет → весь список → одна песня.
- (void)toggleRepeat {
    VKAudioPlayer *player = [VKAudioPlayer shared];
    player.repeatMode = (player.repeatMode + 1) % 3;

    [self refresh];
}

- (void)startDragging { _dragging = YES; }

- (void)finishDragging {
    _dragging = NO;

    VKAudioPlayer *player = [VKAudioPlayer shared];
    if (player.duration > 0) [player seekTo:player.duration * _slider.value];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    return orientation != UIInterfaceOrientationPortraitUpsideDown;
}

@end
