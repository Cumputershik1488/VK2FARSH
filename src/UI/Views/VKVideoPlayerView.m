//
//  VKVideoPlayerView.m
//

#import "VKVideoPlayerView.h"
#import "VKVideo.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKFormat.h"
#import "VKImageLoader.h"
#import "VKStreamServer.h"
#import "VKVideoPlayer.h"

#import <AVFoundation/AVFoundation.h>

static const CGFloat VKVideoBarHeight = 36.0;

/// Что наблюдаем у куска: по готовности снимаем крутилку и возвращаемся
/// на место, с которого переключили качество.
static void *VKVideoItemContext = &VKVideoItemContext;

@interface VKVideoPlayerView () <UIGestureRecognizerDelegate>
@end

@implementation VKVideoPlayerView {
    VKVideo *_video;

    UIView *_screen;              // чёрный прямоугольник под кадром
    UIImageView *_preview;
    UIButton *_bigPlay;
    UIActivityIndicatorView *_spinner;

    AVPlayer *_player;
    AVPlayerItem *_item;
    AVPlayerLayer *_layer;
    id _ticker;                   // наблюдатель времени

    UIView *_bar;
    UIButton *_toggle;
    UILabel *_elapsed;
    UISlider *_slider;
    UILabel *_left;
    UIButton *_qualityButton;
    UIButton *_fullscreenButton;

    BOOL _dragging;

    /// Полный экран: его включает страница, вид только перекладывается.
    BOOL _fullscreen;
    UIButton *_done;

    /// Куда вернуться после смены качества. Ноль — некуда.
    NSTimeInterval _resumeAt;

    /// Что играем — чтобы завести заново, если поток оборвался.
    NSString *_address;

    /// Спрятаны ли кнопки на полном экране и когда прятать следующий раз.
    BOOL _chromeHidden;
    NSTimer *_hideTimer;

    /// Перемотка двойными нажатиями: куда метим, откуда начали считать
    /// и чем показываем набранное.
    NSTimeInterval _skipTarget;
    NSTimeInterval _skipFrom;
    NSTimer *_skipTimer;
    UILabel *_skipLabel;

    /// Растянута ли картинка на весь кадр, с обрезкой поля.
    BOOL _stretched;

    /// Жест разведения уже сработал — до конца жеста больше не слушаем.
    BOOL _pinchHandled;
}

@synthesize quality = _quality;
@synthesize fullscreen = _fullscreen;
@synthesize onFullscreen = _onFullscreen;
@synthesize onQualityTap = _onQualityTap;
@synthesize onStartTap = _onStartTap;

#pragma mark - Размеры

+ (CGFloat)videoHeightForWidth:(CGFloat)width {
    CGSize screen = [UIScreen mainScreen].bounds.size;
    CGFloat shorter = MIN(screen.width, screen.height);

    // Кадр 16:9, но не выше трёх четвертей узкой стороны экрана: на iPad
    // в альбомном положении честные 16:9 съели бы страницу целиком,
    // и до описания с комментариями пришлось бы долго листать.
    return MIN(width * 9.0 / 16.0, shorter * 0.75);
}

+ (CGFloat)heightForWidth:(CGFloat)width {
    return [self videoHeightForWidth:width] + VKVideoBarHeight;
}

#pragma mark - Сборка

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;

    self.backgroundColor = [UIColor blackColor];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    _screen = [[UIView alloc] initWithFrame:CGRectZero];
    _screen.backgroundColor = [UIColor blackColor];
    _screen.clipsToBounds = YES;
    [self addSubview:_screen];

    _preview = [[UIImageView alloc] initWithFrame:CGRectZero];
    _preview.contentMode = UIViewContentModeScaleAspectFit;
    _preview.backgroundColor = [UIColor blackColor];
    [_screen addSubview:_preview];

    _bigPlay = [UIButton buttonWithType:UIButtonTypeCustom];
    [_bigPlay setImage:[VKIcons iconNamed:@"play" size:64.0 color:[UIColor whiteColor]]
              forState:UIControlStateNormal];
    [_bigPlay addTarget:self action:@selector(bigPlayTapped)
       forControlEvents:UIControlEventTouchUpInside];
    [_screen addSubview:_bigPlay];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                UIActivityIndicatorViewStyleWhiteLarge];
    _spinner.hidesWhenStopped = YES;
    [_screen addSubview:_spinner];

    [self buildBar];
    [self watchApplication];

    // Нажатие по кадру показывает и прячет кнопки — но только на полном
    // экране: на странице полоса управления часть раскладки, и прятать
    // её значило бы оставить дырку.
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(screenTapped)];
    tap.delegate = self;
    [_screen addGestureRecognizer:tap];

    // Двойное нажатие перематывает. Одиночному приходится ждать его
    // неудачи: иначе каждое двойное сперва показывало бы кнопки.
    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc]
                                         initWithTarget:self action:@selector(screenDoubleTapped:)];
    doubleTap.numberOfTapsRequired = 2;
    doubleTap.delegate = self;
    [_screen addGestureRecognizer:doubleTap];

    [tap requireGestureRecognizerToFail:doubleTap];

    UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc]
                                       initWithTarget:self action:@selector(pinched:)];
    pinch.delegate = self;
    [_screen addGestureRecognizer:pinch];

    _skipLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _skipLabel.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.6];
    _skipLabel.textColor = [UIColor whiteColor];
    _skipLabel.font = [UIFont boldSystemFontOfSize:20.0];
    _skipLabel.textAlignment = NSTextAlignmentCenter;
    _skipLabel.layer.cornerRadius = 6.0;
    _skipLabel.clipsToBounds = YES;
    _skipLabel.hidden = YES;
    [_screen addSubview:_skipLabel];

    return self;
}

- (void)buildBar {
    _bar = [[UIView alloc] initWithFrame:CGRectZero];
    _bar.backgroundColor = [UIColor colorWithWhite:0.11 alpha:1.0];
    [self addSubview:_bar];

    _toggle = [UIButton buttonWithType:UIButtonTypeCustom];
    [_toggle setImage:[VKIcons iconNamed:@"play" size:18.0 color:[UIColor whiteColor]]
             forState:UIControlStateNormal];
    [_toggle addTarget:self action:@selector(toggleTapped)
      forControlEvents:UIControlEventTouchUpInside];
    [_bar addSubview:_toggle];

    _elapsed = [self timeLabel];
    _elapsed.textAlignment = NSTextAlignmentLeft;
    [_bar addSubview:_elapsed];

    _left = [self timeLabel];
    _left.textAlignment = NSTextAlignmentRight;
    [_bar addSubview:_left];

    _slider = [[UISlider alloc] initWithFrame:CGRectZero];
    _slider.minimumValue = 0.0;
    _slider.maximumValue = 1.0;

    if ([_slider respondsToSelector:@selector(setMinimumTrackTintColor:)]) {
        _slider.minimumTrackTintColor = [VKTheme blue];
        _slider.maximumTrackTintColor = [UIColor colorWithWhite:0.35 alpha:1.0];
    }

    // Пока палец на ползунке, время с проигрывателя не подтягивается:
    // иначе он дёргает ползунок обратно прямо под пальцем.
    [_slider addTarget:self action:@selector(sliderGrabbed)
      forControlEvents:UIControlEventTouchDown];
    [_slider addTarget:self action:@selector(sliderMoved)
      forControlEvents:UIControlEventValueChanged];
    [_slider addTarget:self action:@selector(sliderReleased)
      forControlEvents:(UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                        UIControlEventTouchCancel)];
    [_bar addSubview:_slider];

    _qualityButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _qualityButton.titleLabel.font = [UIFont boldSystemFontOfSize:11.0];
    _qualityButton.layer.borderWidth = 1.0;
    _qualityButton.layer.borderColor = [UIColor colorWithWhite:0.45 alpha:1.0].CGColor;
    _qualityButton.layer.cornerRadius = 3.0;
    [_qualityButton setTitle:@"авто" forState:UIControlStateNormal];
    [_qualityButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_qualityButton addTarget:self action:@selector(qualityTapped)
             forControlEvents:UIControlEventTouchUpInside];
    [_bar addSubview:_qualityButton];

    _fullscreenButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [_fullscreenButton setImage:[VKIcons iconNamed:@"expand" size:18.0 color:[UIColor whiteColor]]
                       forState:UIControlStateNormal];
    [_fullscreenButton addTarget:self action:@selector(fullscreenTapped)
                forControlEvents:UIControlEventTouchUpInside];
    [_bar addSubview:_fullscreenButton];
}

- (UILabel *)timeLabel {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont systemFontOfSize:11.0];
    label.textColor = [UIColor colorWithWhite:0.8 alpha:1.0];
    label.text = @"0:00";
    return label;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.bounds.size.width;
    BOOL full = _fullscreen;

    /*
     * На полном экране кадр занимает всё, а полоса управления лежит
     * поверх него — полупрозрачной лентой у нижнего края. Так она
     * может исчезать и возвращаться, не двигая картинку: если бы она
     * стояла под кадром, как на странице, каждое появление дёргало бы
     * изображение на тридцать шесть точек.
     */
    CGFloat video = full
        ? MAX(self.bounds.size.height, 1.0)
        : [[self class] videoHeightForWidth:width];

    _bar.backgroundColor = full
        ? [UIColor colorWithWhite:0.0 alpha:0.55]
        : [UIColor colorWithWhite:0.11 alpha:1.0];

    _screen.frame = CGRectMake(0, 0, width, video);
    _preview.frame = _screen.bounds;
    _layer.frame = _screen.bounds;

    _bigPlay.frame = CGRectMake((width - 80) / 2, (video - 80) / 2, 80, 80);
    _skipLabel.frame = CGRectMake((width - 120) / 2, video / 2 - 22, 120, 44);
    _spinner.center = CGPointMake(width / 2, video / 2);

    _bar.frame = full
        ? CGRectMake(0, self.bounds.size.height - VKVideoBarHeight, width, VKVideoBarHeight)
        : CGRectMake(0, video, width, VKVideoBarHeight);

    // Слева направо: кнопка, время, ползунок, время, качество, полный экран.
    // Ползунку достаётся всё, что осталось, — и на узком экране это
    // немного, зато остальное всегда на месте.
    CGFloat x = 4.0;

    _toggle.frame = CGRectMake(x, 0, 32, VKVideoBarHeight);
    x += 32;

    _elapsed.frame = CGRectMake(x, 0, 34, VKVideoBarHeight);
    x += 36;

    CGFloat right = width - 4.0;

    _fullscreenButton.frame = CGRectMake(right - 30, 0, 30, VKVideoBarHeight);
    right -= 34;

    _qualityButton.frame = CGRectMake(right - 44, (VKVideoBarHeight - 20) / 2, 44, 20);
    right -= 48;

    _left.frame = CGRectMake(right - 38, 0, 38, VKVideoBarHeight);
    right -= 42;

    _slider.frame = CGRectMake(x, (VKVideoBarHeight - 24) / 2, MAX(right - x, 20), 24);

    // Кнопка выхода — только на полном экране, в правом верхнем углу.
    // Отступ простой: окно полного экрана лежит выше полосы состояния,
    // и прятаться под неё кнопке негде.
    _done.hidden = !_fullscreen;
    _done.frame = CGRectMake(width - 86, 12, 74, 30);
}

#pragma mark - Запись

- (void)setVideo:(VKVideo *)video {
    _video = video;

    [VKImageLoader loadURL:video.previewURL intoImage:_preview placeholder:nil];

    _left.text = VKFormatDuration(video.duration);
    _bigPlay.hidden = NO;

    [self updateQualityTitle];
}

- (void)updateQualityTitle {
    NSString *title = _quality > 0
        ? [NSString stringWithFormat:@"%ldp", (long)_quality]
        : @"авто";

    [_qualityButton setTitle:title forState:UIControlStateNormal];
}

#pragma mark - Проигрывание

/**
 * Откуда брать запись.
 *
 * Сначала плейлист: у длинной записи это разница между «пошло сразу»
 * и «полминуты чёрного экрана». У mp4 оглавление лежит в конце файла,
 * и проигрыватель до первого кадра успевает сходить к серверу десяток
 * раз; у плейлиста оглавление — он сам, а дальше идут куски по десять
 * секунд.
 *
 * Файл остаётся на случай, когда плейлиста у записи нет вовсе.
 */
- (NSString *)addressForQuality:(NSInteger)quality {
    VKStreamServer *server = [VKStreamServer shared];

    if (_video.hlsURL.length > 0) {
        NSString *playlist = [server addressForPlaylist:_video.hlsURL quality:quality];
        if (playlist.length > 0) return playlist;
    }

    NSString *file = [_video urlForQuality:quality];
    if (file.length == 0) return nil;

    return [server addressForVideo:file];
}

- (void)playQuality:(NSInteger)quality {
    if (_video == nil) return;

    NSInteger picked = [_video qualityNearest:quality];
    if (picked <= 0 && _video.hlsURL.length == 0) return;

    NSString *local = [self addressForQuality:quality];

    if (local.length == 0) {
        NSLog(@"[VK2U/видео] нечего показывать в качестве %ld", (long)quality);
        return;
    }

    // Смена качества на ходу: возвращаемся туда же, где были. Иначе
    // переключение отбрасывало бы в начало получасовой записи.
    if (_player != nil && _quality > 0) {
        _resumeAt = [self currentTime];
        if (_resumeAt < 0 || _resumeAt != _resumeAt) _resumeAt = 0;   // NaN до начала
    }

    _quality = picked > 0 ? picked : quality;
    [self updateQualityTitle];

    NSLog(@"[VK2U/видео] показываю %@ в %ldp%@", [_video identifier], (long)_quality,
          (_video.hlsURL.length > 0 ? @" плейлистом" : @" файлом"));

    [self attachItemWithAddress:local];

    _bigPlay.hidden = YES;
    _preview.hidden = YES;
    [_spinner startAnimating];

    [_player play];
}

- (void)attachItemWithAddress:(NSString *)address {
    [self dropItem];

    _address = [address copy];

    // Звук — через общую с музыкой сессию: иначе при запертом экране
    // система считает запись «сигналом» и глушит её вместе с экраном,
    // а в фоне не даёт звучать вовсе.
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback error:NULL];
    [session setActive:YES error:NULL];

    _item = [AVPlayerItem playerItemWithURL:[NSURL URLWithString:address]];

    [_item addObserver:self forKeyPath:@"status" options:0 context:VKVideoItemContext];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playedToEnd)
                                                 name:AVPlayerItemDidPlayToEndTimeNotification
                                               object:_item];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(streamBroke)
                                                 name:AVPlayerItemFailedToPlayToEndTimeNotification
                                               object:_item];

    if (_player == nil) {
        _player = [AVPlayer playerWithPlayerItem:_item];

        _layer = [AVPlayerLayer playerLayerWithPlayer:_player];
        _layer.videoGravity = AVLayerVideoGravityResizeAspect;
        _layer.frame = _screen.bounds;
        [_screen.layer insertSublayer:_layer atIndex:0];

        [self startTicking];
        [VKVideoPlayer attach:_player title:_video.title cover:_video.previewURL];
    } else {
        [_player replaceCurrentItemWithPlayerItem:_item];
    }
}

- (void)dropItem {
    if (_item == nil) return;

    [[NSNotificationCenter defaultCenter]
        removeObserver:self
                  name:AVPlayerItemFailedToPlayToEndTimeNotification
                object:_item];

    [[NSNotificationCenter defaultCenter]
        removeObserver:self
                  name:AVPlayerItemDidPlayToEndTimeNotification
                object:_item];

    [_item removeObserver:self forKeyPath:@"status" context:VKVideoItemContext];
    _item = nil;
}

- (void)stop {
    [self stopTicking];

    [_hideTimer invalidate];
    _hideTimer = nil;

    [_skipTimer invalidate];
    _skipTimer = nil;

    if (_player == nil) return;

    [VKVideoPlayer detach:_player];

    [_player pause];
    [self dropItem];

    [_layer removeFromSuperlayer];
    _layer = nil;
    _player = nil;
}

- (void)dealloc {
    [self stop];

    // Подписки на уход в фон снимаются только здесь: после stop вид ещё
    // может пригодиться, а вот после dealloc — уже нет.
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Состояние

- (void)observeValueForKeyPath:(NSString *)path
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    if (context != VKVideoItemContext) {
        [super observeValueForKeyPath:path ofObject:object change:change context:context];
        return;
    }

    if (_item.status == AVPlayerItemStatusReadyToPlay) {
        [_spinner stopAnimating];

        // Место, на котором остановились до смены качества. Раньше
        // готовности перемотку проигрыватель молча забывает.
        if (_resumeAt > 0) {
            [_player seekToTime:CMTimeMakeWithSeconds(_resumeAt, 600)];
            _resumeAt = 0;
        }

        [_player play];
        [self updateToggle];
        [VKVideoPlayer refreshNowPlaying];
        return;
    }

    if (_item.status == AVPlayerItemStatusFailed) {
        [_spinner stopAnimating];

        NSLog(@"[VK2U/видео] проигрывание оборвалось: %@",
              _item.error != nil ? _item.error.localizedDescription : @"причина не названа");

        _preview.hidden = NO;
        _bigPlay.hidden = NO;
    }
}

- (void)playedToEnd {
    [_spinner stopAnimating];

    // Досмотрели до конца — возвращаем превью с кнопкой, чтобы было
    // видно, что запись кончилась, а не оборвалась.
    _preview.hidden = NO;
    _bigPlay.hidden = NO;
    _slider.value = 0.0;
    _elapsed.text = @"0:00";

    [self updateToggle];
    [VKVideoPlayer refreshNowPlaying];
}

- (BOOL)playing {
    return _player != nil && _player.rate > 0.01;
}

- (void)updateToggle {
    [_toggle setImage:[VKIcons iconNamed:([self playing] ? @"pause" : @"play")
                                    size:18.0 color:[UIColor whiteColor]]
             forState:UIControlStateNormal];
}

#pragma mark - Кнопки на полном экране

/**
 * Сколько ждать, прежде чем убрать кнопки.
 *
 * Три секунды — столько же, сколько у системного проигрывателя:
 * успеваешь прочитать время и дотянуться до ползунка, но кнопки
 * не висят над записью всё время.
 */
static const NSTimeInterval VKVideoChromeDelay = 3.0;

- (void)showChrome {
    _chromeHidden = NO;

    [UIView beginAnimations:nil context:NULL];
    [UIView setAnimationDuration:0.2];

    _bar.alpha = 1.0;
    _done.alpha = 1.0;

    [UIView commitAnimations];
}

- (void)hideChrome {
    if (!_fullscreen) return;

    // Пока запись стоит, кнопки остаются: человек их и ждёт, чтобы
    // продолжить, а не гадать, куда нажать.
    if (![self playing]) return;

    _chromeHidden = YES;

    [UIView beginAnimations:nil context:NULL];
    [UIView setAnimationDuration:0.3];

    _bar.alpha = 0.0;
    _done.alpha = 0.0;

    [UIView commitAnimations];
}

/// Показать кнопки и завести отсчёт до их исчезновения. Зовётся после
/// каждого прикосновения: пока человек что-то делает, они не пропадают.
- (void)armChrome {
    [_hideTimer invalidate];
    _hideTimer = nil;

    [self showChrome];

    if (!_fullscreen) return;

    _hideTimer = [NSTimer scheduledTimerWithTimeInterval:VKVideoChromeDelay
                                                  target:self
                                                selector:@selector(hideChrome)
                                                userInfo:nil
                                                 repeats:NO];
}

/// Касание по кнопке достаётся кнопке: распознаватель нажатий стоит
/// на всём кадре, и без этого он отнимал бы нажатие у большой кнопки
/// воспроизведения, стоящей посередине.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer
       shouldReceiveTouch:(UITouch *)touch {
    return ![touch.view isKindOfClass:[UIControl class]];
}

- (void)screenTapped {
    if (!_fullscreen) return;

    if (_chromeHidden) {
        [self armChrome];
    } else {
        [_hideTimer invalidate];
        _hideTimer = nil;
        [self hideChrome];
    }
}

#pragma mark - Жесты

/**
 * Насколько прыгать двойным нажатием.
 *
 * Вперёд пятнадцать, назад пять — как просят, и это не прихоть: вперёд
 * обычно пролистывают заставку или рекламу, а назад возвращаются к фразе,
 * которую не расслышали, и там нужна точность.
 */
static const NSTimeInterval VKVideoSkipForward = 15.0;
static const NSTimeInterval VKVideoSkipBack = 5.0;

/// Сколько ждём следующего нажатия, прежде чем прыгнуть. Пока ждём,
/// нажатия складываются: три подряд — это сорок пять секунд, а не три
/// прыжка по пятнадцать с перезагрузкой куска на каждом.
static const NSTimeInterval VKVideoSkipWindow = 0.6;

- (void)screenDoubleTapped:(UITapGestureRecognizer *)gesture {
    if (_player == nil) return;

    NSTimeInterval duration = [self duration];
    if (duration <= 0) return;

    CGPoint where = [gesture locationInView:_screen];
    BOOL forward = (where.x > _screen.bounds.size.width / 2.0);

    // Первое нажатие в череде: считаем от того места, где сейчас стоим.
    if (_skipTimer == nil) {
        _skipFrom = [self currentTime];
        _skipTarget = _skipFrom;
    }

    _skipTarget += forward ? VKVideoSkipForward : -VKVideoSkipBack;

    if (_skipTarget < 0) _skipTarget = 0;
    if (_skipTarget > duration) _skipTarget = duration;

    NSTimeInterval gathered = _skipTarget - _skipFrom;

    _skipLabel.text = [NSString stringWithFormat:@"%@%ld с",
                       (gathered >= 0 ? @"+" : @"−"), (long)ABS((long)gathered)];
    _skipLabel.hidden = NO;

    [_skipTimer invalidate];
    _skipTimer = [NSTimer scheduledTimerWithTimeInterval:VKVideoSkipWindow
                                                  target:self
                                                selector:@selector(performSkip)
                                                userInfo:nil
                                                 repeats:NO];

    [self armChrome];
}

- (void)performSkip {
    [_skipTimer invalidate];
    _skipTimer = nil;

    _skipLabel.hidden = YES;

    if (_player == nil) return;

    [_player seekToTime:CMTimeMakeWithSeconds(_skipTarget, 600)];
    [VKVideoPlayer refreshNowPlaying];
}

/**
 * Разведение и сведение пальцев.
 *
 * Лесенка из трёх ступеней, и на каждой жест значит своё:
 *
 *   окно → развели → полный экран;
 *   полный экран → развели → картинка растянута во весь кадр, поля
 *   обрезаны;
 *   растянутая → свели → обратно с полями;
 *   полный экран с полями → свели → обратно в окно.
 *
 * Внутри одного жеста срабатываем один раз: пальцы разводят плавно,
 * и без этого одно движение пролетало бы сразу через все ступени.
 */
- (void)pinched:(UIPinchGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        _pinchHandled = NO;
        return;
    }

    if (gesture.state != UIGestureRecognizerStateChanged) return;
    if (_pinchHandled) return;

    CGFloat scale = gesture.scale;

    if (scale > 1.25) {
        _pinchHandled = YES;

        if (!_fullscreen) {
            [self fullscreenTapped];
        } else if (!_stretched) {
            [self setStretched:YES];
        }

        return;
    }

    if (scale < 0.8) {
        _pinchHandled = YES;

        if (_stretched) {
            [self setStretched:NO];
        } else if (_fullscreen) {
            [self fullscreenTapped];
        }
    }
}

/// Растянуть картинку на весь кадр (обрезав то, что не влезло) или
/// вернуть её целиком, с полями по краям.
- (void)setStretched:(BOOL)stretched {
    _stretched = stretched;

    _layer.videoGravity = stretched
        ? AVLayerVideoGravityResizeAspectFill
        : AVLayerVideoGravityResizeAspect;

    _preview.contentMode = stretched
        ? UIViewContentModeScaleAspectFill
        : UIViewContentModeScaleAspectFit;

    [self armChrome];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

#pragma mark - Фон

/**
 * В фоне звук продолжается, а картинка — нет.
 *
 * Слой с видео, оставшийся привязанным к проигрывателю, система в фоне
 * не терпит: она останавливает воспроизведение целиком. Поэтому на входе
 * в фон проигрыватель от слоя отвязывается — звук идёт дальше, на
 * запертом экране видны название и кнопки (см. VKVideoPlayer.h), —
 * а на возвращении слой получает проигрыватель обратно.
 */
- (void)watchApplication {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];

    [center addObserver:self selector:@selector(wentToBackground)
                   name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(cameToForeground)
                   name:UIApplicationWillEnterForegroundNotification object:nil];
}

- (void)wentToBackground {
    if (_layer != nil) _layer.player = nil;
}

- (void)cameToForeground {
    if (_layer != nil && _player != nil) _layer.player = _player;

    // Пока приложение спало, система закрыла сокеты, и поток мог
    // оборваться. Заводим его заново с того места, где остановились, —
    // иначе запись после возвращения просто мертва.
    if (_item != nil && _item.status == AVPlayerItemStatusFailed) [self revive];
}

/// Поднять поток заново с текущего места.
- (void)revive {
    if (_address.length == 0) return;

    NSTimeInterval at = [self currentTime];
    if (at > 0) _resumeAt = at;

    NSLog(@"[VK2U/видео] поток оборвался — завожу заново с %.0f с", _resumeAt);

    [self attachItemWithAddress:_address];
    [_player play];
}

- (void)streamBroke {
    [self revive];
}

#pragma mark - Кнопки

- (void)bigPlayTapped {
    if (_quality > 0) {
        [self playQuality:_quality];
        return;
    }

    if (_onStartTap != nil) _onStartTap();
}

- (void)toggleTapped {
    [self armChrome];

    if (_player == nil) {
        [self bigPlayTapped];
        return;
    }

    if ([self playing]) {
        [_player pause];
    } else {
        [_player play];
    }

    [self updateToggle];
    [VKVideoPlayer refreshNowPlaying];
}

- (void)qualityTapped {
    [self armChrome];

    if (_onQualityTap != nil) _onQualityTap();
}

/**
 * Полный экран — свой.
 *
 * У AVPlayer готового полного экрана нет, и это к лучшему: кнопки у нас
 * тоже свои, и в чужом слое они бы не показались. Вид переезжает
 * в окно поверх всего, а по выходе возвращается туда, где стоял.
 */
- (void)fullscreenTapped {
    if (_player == nil) {
        [self bigPlayTapped];
        return;
    }

    if (_onFullscreen != nil) _onFullscreen();
}

/**
 * Вид развернули или вернули.
 *
 * Здесь только своё: полоса управления переезжает поверх кадра, кнопка
 * «Готово» появляется и исчезает, картинка распрямляется. Всё остальное —
 * прятать страницу, полосу заголовка и полосу состояния, разрешать
 * поворот набок — делает тот, кто это переключение и заказал.
 */
- (void)setFullscreen:(BOOL)fullscreen {
    if (_fullscreen == fullscreen) return;

    _fullscreen = fullscreen;

    if (fullscreen) {
        _done = [UIButton buttonWithType:UIButtonTypeCustom];
        _done.titleLabel.font = [UIFont boldSystemFontOfSize:14.0];
        _done.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.5];
        _done.layer.cornerRadius = 4.0;
        [_done setTitle:@"Готово" forState:UIControlStateNormal];
        [_done setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [_done addTarget:self action:@selector(fullscreenTapped)
        forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_done];

        [self armChrome];
    } else {
        [_hideTimer invalidate];
        _hideTimer = nil;

        [_done removeFromSuperview];
        _done = nil;

        // На странице кнопки видны всегда, а картинка — целиком:
        // обрезать её по краям в маленьком кадре незачем.
        _chromeHidden = NO;
        _bar.alpha = 1.0;

        if (_stretched) [self setStretched:NO];
    }

    [self setNeedsLayout];
}

#pragma mark - Ползунок

- (NSTimeInterval)currentTime {
    if (_player == nil) return 0.0;

    Float64 seconds = CMTimeGetSeconds([_player currentTime]);
    return (seconds == seconds && seconds > 0) ? (NSTimeInterval)seconds : 0.0;
}

- (NSTimeInterval)duration {
    if (_item != nil) {
        Float64 seconds = CMTimeGetSeconds(_item.duration);
        if (seconds == seconds && seconds > 0) return (NSTimeInterval)seconds;
    }

    // Пока кусок не готов, длительность берём из ответа сервера: ползунок
    // должен быть осмысленным с первой секунды.
    return _video.duration;
}

- (void)startTicking {
    if (_ticker != nil || _player == nil) return;

    __weak VKVideoPlayerView *weakSelf = self;

    _ticker = [_player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(0.3, 600)
                                                    queue:NULL
                                               usingBlock:^(CMTime time) {
        [weakSelf tick];
    }];
}

- (void)stopTicking {
    if (_ticker == nil) return;

    [_player removeTimeObserver:_ticker];
    _ticker = nil;
}

- (void)tick {
    if (_dragging) return;

    NSTimeInterval duration = [self duration];
    NSTimeInterval now = [self currentTime];

    if (duration <= 0) return;

    _slider.value = (float)(now / duration);
    _elapsed.text = VKFormatDuration((NSInteger)now);
    _left.text = VKFormatDuration((NSInteger)(duration - now));

    [self updateToggle];
}

- (void)sliderGrabbed {
    _dragging = YES;
    [self armChrome];
}

- (void)sliderMoved {
    NSTimeInterval duration = [self duration];
    if (duration <= 0) return;

    NSTimeInterval at = duration * _slider.value;
    _elapsed.text = VKFormatDuration((NSInteger)at);
    _left.text = VKFormatDuration((NSInteger)(duration - at));
}

- (void)sliderReleased {
    _dragging = NO;
    [self armChrome];

    NSTimeInterval duration = [self duration];
    if (_player == nil || duration <= 0) return;

    [_player seekToTime:CMTimeMakeWithSeconds(duration * _slider.value, 600)];
    [VKVideoPlayer refreshNowPlaying];
}

@end
