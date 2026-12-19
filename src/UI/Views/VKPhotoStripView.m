//
//  VKPhotoStripView.m
//

#import "VKPhotoStripView.h"
#import "VKAttachment.h"
#import "VKTheme.h"
#import "VKImageLoader.h"

/// Сторона квадратика и промежуток между ними. Шестьдесят точек — это
/// примерно ноготь большого пальца: меньше уже не разглядеть, что на снимке,
/// больше — и в ряд помещается всего три.
static const CGFloat VKStripSide = 60.0;
static const CGFloat VKStripGap = 4.0;

@implementation VKPhotoStripView {
    NSArray *_photos;
    NSMutableArray *_views;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _views = [NSMutableArray array];
        self.backgroundColor = [UIColor clearColor];
    }
    return self;
}

+ (NSInteger)countForWidth:(CGFloat)width {
    if (width < VKStripSide) return 0;

    NSInteger fits = (NSInteger)((width + VKStripGap) / (VKStripSide + VKStripGap));

    // Больше десятка не просим: дальше это уже не «последние снимки»,
    // а половина альбома, которую всё равно никто не разглядывает.
    return MIN(fits, 10);
}

- (CGFloat)heightForWidth:(CGFloat)width {
    if (_photos.count == 0) return 0.0;
    return VKStripSide;
}

- (NSArray *)photos { return _photos; }

- (void)setPhotos:(NSArray *)photos {
    _photos = photos;

    for (UIView *view in _views) [view removeFromSuperview];
    [_views removeAllObjects];

    for (NSUInteger i = 0; i < photos.count; i++) {
        VKAttachment *photo = [photos objectAtIndex:i];

        UIButton *square = [UIButton buttonWithType:UIButtonTypeCustom];
        square.backgroundColor = [VKTheme headerTile];
        square.clipsToBounds = YES;
        square.layer.cornerRadius = 2.0;

        // Со сдвигом — по той же причине, что и в плитках счётчиков:
        // квадратик с тегом 1 на запрос своей картинки отдавал себя.
        square.tag = 100 + (NSInteger)i;
        [square addTarget:self action:@selector(tapped:)
         forControlEvents:UIControlEventTouchUpInside];

        UIImageView *picture = [[UIImageView alloc] initWithFrame:
                                CGRectMake(0, 0, VKStripSide, VKStripSide)];
        picture.contentMode = UIViewContentModeScaleAspectFill;
        picture.clipsToBounds = YES;
        picture.tag = 1;
        [square addSubview:picture];

        [VKImageLoader loadURL:photo.previewURL intoImage:picture placeholder:nil];

        [self addSubview:square];
        [_views addObject:square];
    }

    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.bounds.size.width;
    if (width < 1.0 || _views.count == 0) return;

    // Квадратики растягиваются на всю ширину поровну: иначе справа
    // остаётся полоска пустоты, и ряд выглядит недорисованным.
    NSUInteger count = _views.count;
    CGFloat side = (width - (count - 1) * VKStripGap) / count;

    for (NSUInteger i = 0; i < count; i++) {
        UIView *square = [_views objectAtIndex:i];
        square.frame = CGRectMake(i * (side + VKStripGap), 0, side, VKStripSide);

        UIView *picture = [square viewWithTag:1];
        picture.frame = square.bounds;
    }
}

- (void)tapped:(UIButton *)square {
    if (self.onTap != nil) self.onTap(square.tag - 100);
}

@end
