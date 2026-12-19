//
//  VKVideoOverlayView.m
//

#import "VKVideoOverlayView.h"
#import "VKFormat.h"

static const CGFloat VKVideoCaptionHeight = 28.0;
static const CGFloat VKVideoPlaySide = 56.0;

@implementation VKVideoOverlayView {
    UIImageView *_play;
    UIView *_caption;
    UILabel *_title;
    UILabel *_duration;
}

+ (CGFloat)captionHeight { return VKVideoCaptionHeight; }

/**
 * Кнопка воспроизведения: белый треугольник в полупрозрачном кружке.
 *
 * Рисуется кодом и один раз на размер — как и все прочие значки
 * (см. VKIcons.h о том, почему не картинкой). Кружок нужен затем, чтобы
 * треугольник был виден и на светлом кадре, и на тёмном.
 */
+ (UIImage *)playImageWithSide:(CGFloat)side {
    // Ноль приходит, пока кадру не задали размер: ячейку успевают
    // заполнить раньше, чем разложить. Рисовать в контекст нулевого
    // размера нельзя — он отдаёт nil, а nil, положенный в словарь,
    // роняет приложение (в журнале: «setObjectForKey: object cannot
    // be nil (key: 0.0)»).
    if (side < 1.0) return nil;

    static NSMutableDictionary *cache = nil;
    if (cache == nil) cache = [NSMutableDictionary dictionary];

    NSNumber *key = [NSNumber numberWithDouble:side];
    UIImage *ready = [cache objectForKey:key];
    if (ready != nil) return ready;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:0.0 alpha:0.45].CGColor);
    CGContextFillEllipseInRect(context, CGRectMake(0, 0, side, side));

    CGContextSetStrokeColorWithColor(context, [UIColor colorWithWhite:1.0 alpha:0.9].CGColor);
    CGContextSetLineWidth(context, side * 0.03);
    CGContextStrokeEllipseInRect(context, CGRectMake(side * 0.015, side * 0.015,
                                                     side * 0.97, side * 0.97));

    // Треугольник чуть правее середины: у равнобедренного треугольника
    // зрительный центр смещён к основанию, и поставленный ровно
    // по центру он кажется съехавшим влево.
    CGContextSetFillColorWithColor(context, [UIColor whiteColor].CGColor);
    CGContextMoveToPoint(context, side * 0.40, side * 0.30);
    CGContextAddLineToPoint(context, side * 0.72, side * 0.50);
    CGContextAddLineToPoint(context, side * 0.40, side * 0.70);
    CGContextClosePath(context);
    CGContextFillPath(context);

    ready = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    if (ready == nil) return nil;

    [cache setObject:ready forKey:key];
    return ready;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;

    self.backgroundColor = [UIColor clearColor];
    self.userInteractionEnabled = NO;
    self.clipsToBounds = YES;

    _play = [[UIImageView alloc] initWithImage:
             [[self class] playImageWithSide:VKVideoPlaySide]];
    [self addSubview:_play];

    _caption = [[UIView alloc] initWithFrame:CGRectZero];
    _caption.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    [self addSubview:_caption];

    _title = [[UILabel alloc] initWithFrame:CGRectZero];
    _title.backgroundColor = [UIColor clearColor];
    _title.font = [UIFont boldSystemFontOfSize:12.0];
    _title.textColor = [UIColor whiteColor];
    [_caption addSubview:_title];

    _duration = [[UILabel alloc] initWithFrame:CGRectZero];
    _duration.backgroundColor = [UIColor clearColor];
    _duration.font = [UIFont systemFontOfSize:12.0];
    _duration.textColor = [UIColor colorWithWhite:1.0 alpha:0.85];
    _duration.textAlignment = NSTextAlignmentRight;
    [_caption addSubview:_duration];

    return self;
}

- (void)setTitle:(NSString *)title duration:(NSInteger)seconds {
    _title.text = title;
    _duration.text = seconds > 0 ? VKFormatDuration(seconds) : @"";

    // Полоса без единой надписи — просто затемнение внизу кадра,
    // и она там не нужна.
    _caption.hidden = (title.length == 0 && seconds <= 0);

    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;

    // На узком кадре кнопка мельчает: в переписке пузырь бывает
    // и в половину экрана, и кружок в 56 точек занял бы его целиком.
    CGFloat side = MIN(VKVideoPlaySide, MIN(width, height) * 0.45);

    _play.hidden = (side < 1.0);

    if (!_play.hidden) {
        _play.image = [[self class] playImageWithSide:side];
        _play.frame = CGRectMake((width - side) / 2.0, (height - side) / 2.0, side, side);
    }

    _caption.frame = CGRectMake(0, height - VKVideoCaptionHeight, width, VKVideoCaptionHeight);

    CGFloat right = _duration.text.length > 0 ? 44.0 : 0.0;

    _title.frame = CGRectMake(8, 0, MAX(width - 16 - right, 20.0), VKVideoCaptionHeight);
    _duration.frame = CGRectMake(width - right - 8, 0, right, VKVideoCaptionHeight);
}

@end
