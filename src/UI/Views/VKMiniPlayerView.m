//
//  VKMiniPlayerView.m
//

#import "VKMiniPlayerView.h"
#import "VKAudioPlayer.h"
#import "VKAttachment.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKImageLoader.h"
#import "VKCovers.h"

static const CGFloat VKMiniPlayerHeight = 56.0;
static const CGFloat VKMiniCover = 44.0;

@implementation VKMiniPlayerView {
    UIImageView *_cover;
    UILabel *_title;
    UILabel *_artist;
    UIButton *_toggle;
    UIButton *_next;
    UIView *_progress;
    UIActivityIndicatorView *_spinner;
}

+ (CGFloat)height { return VKMiniPlayerHeight; }

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;

    // Полоса тёмная — как мини-плеер в клиенте под Windows Phone. На светлом
    // списке музыки она так не сливается с последней строкой и видна боковым
    // зрением, когда песня меняется сама.
    self.backgroundColor = [VKTheme miniPlayerBackground];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;

    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, frame.size.width, 0.5)];
    line.backgroundColor = [VKTheme miniPlayerBackground];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self addSubview:line];

    // В духе iOS 6 — тёмный градиент со светлой линией сверху, как нижние
    // панели тех лет: так полоса выглядит лежащей поверх списка.
    if ([VKTheme skeuomorphic]) {
        UIColor *base = [VKTheme miniPlayerBackground];
        UIImageView *shade = [[UIImageView alloc] initWithImage:
            [VKTheme gradientFrom:[VKTheme color:base shiftedBy:0.08]
                               to:[VKTheme color:base shiftedBy:-0.04]
                           height:VKMiniPlayerHeight
                             edge:[VKTheme color:base shiftedBy:0.20]
                         atBottom:NO]];
        shade.frame = CGRectMake(0, 0, frame.size.width, VKMiniPlayerHeight);
        shade.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:shade];
    }

    _cover = [[UIImageView alloc] initWithFrame:CGRectMake(6, 6, VKMiniCover, VKMiniCover)];
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.clipsToBounds = YES;
    _cover.backgroundColor = [VKTheme pageBackground];
    [self addSubview:_cover];

    _title = [[UILabel alloc] initWithFrame:CGRectZero];
    _title.font = [UIFont boldSystemFontOfSize:14.0];
    _title.textColor = [UIColor whiteColor];
    _title.backgroundColor = [UIColor clearColor];
    [self addSubview:_title];

    _artist = [[UILabel alloc] initWithFrame:CGRectZero];
    _artist.font = [VKTheme smallFont];
    _artist.textColor = [VKTheme headerSecondaryText];
    _artist.backgroundColor = [UIColor clearColor];
    [self addSubview:_artist];

    _toggle = [UIButton buttonWithType:UIButtonTypeCustom];
    [_toggle addTarget:self action:@selector(toggle)
      forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_toggle];

    _next = [UIButton buttonWithType:UIButtonTypeCustom];
    [_next setImage:[VKIcons iconNamed:@"player_next" size:22.0 color:[UIColor whiteColor]]
           forState:UIControlStateNormal];
    [_next addTarget:self action:@selector(skip) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_next];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                UIActivityIndicatorViewStyleWhite];
    [self addSubview:_spinner];

    // Тонкая полоска пройденного — вместо ползунка: на 56 точках высоты
    // ползунок не ухватить пальцем, а видеть, сколько осталось, хочется.
    _progress = [[UIView alloc] initWithFrame:CGRectZero];
    _progress.backgroundColor = [VKTheme blue];
    [self addSubview:_progress];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(open)];
    [self addGestureRecognizer:tap];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refresh)
                                                 name:VKAudioPlayerChangedNotification
                                               object:nil];

    [self refresh];

    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.bounds.size.width;
    CGFloat right = width - 8;

    _next.frame = CGRectMake(right - 44, 8, 40, 40);
    _toggle.frame = CGRectMake(right - 88, 8, 40, 40);
    _spinner.center = CGPointMake(right - 68, 28);

    CGFloat left = 6 + VKMiniCover + 10;
    CGFloat available = right - 92 - left;

    _title.frame = CGRectMake(left, 10, available, 18);
    _artist.frame = CGRectMake(left, 28, available, 16);

    VKAudioPlayer *player = [VKAudioPlayer shared];
    CGFloat share = player.duration > 0 ? (CGFloat)(player.position / player.duration) : 0.0;

    _progress.frame = CGRectMake(0, VKMiniPlayerHeight - 2, width * share, 2);
}

- (void)refresh {
    VKAudioPlayer *player = [VKAudioPlayer shared];
    VKAttachment *track = player.current;

    self.hidden = (track == nil);
    if (track == nil) return;

    _title.text = track.title;
    _artist.text = track.subtitle;

    if (player.loading) {
        [_spinner startAnimating];
        _toggle.hidden = YES;
    } else {
        [_spinner stopAnimating];
        _toggle.hidden = NO;

        [_toggle setImage:[VKIcons iconNamed:(player.playing ? @"player_pause" : @"player_play")
                                        size:24.0
                                       color:[UIColor whiteColor]]
                 forState:UIControlStateNormal];
    }

    [VKCovers loadCoverForTrack:track
                      intoImage:_cover
                    placeholder:[VKTheme trackPlaceholderWithSide:VKMiniCover]];

    [self setNeedsLayout];
}

- (void)toggle { [[VKAudioPlayer shared] togglePause]; }
- (void)skip   { [[VKAudioPlayer shared] next]; }

- (void)open {
    if (self.onOpen != nil) self.onOpen();
}

@end
