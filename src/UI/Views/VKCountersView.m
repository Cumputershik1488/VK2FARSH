//
//  VKCountersView.m
//

#import "VKCountersView.h"
#import "VKTheme.h"
#import "VKFormat.h"

static const CGFloat VKTileHeight = 56.0;
static const CGFloat VKTileGap = 6.0;

@implementation VKCountersView {
    NSArray *_items;
    NSMutableArray *_tiles;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _tiles = [NSMutableArray array];
        self.backgroundColor = [UIColor clearColor];
    }
    return self;
}

/// Сколько плиток влезает в ряд. Три — как в том самом клиенте; на узком
/// экране в портрете ширина плитки выходит около сотни точек, и число
/// с подписью помещаются. На iPad плиток в ряд больше не делаем: растянуть
/// три штуки на семьсот точек некрасиво, но понятно, а шесть подряд
/// читаются уже как таблица.
- (NSUInteger)columnsForWidth:(CGFloat)width {
    if (width < 260.0) return 2;
    return 3;
}

- (CGFloat)heightForWidth:(CGFloat)width {
    if (_items.count == 0) return 0.0;

    NSUInteger columns = [self columnsForWidth:width];
    NSUInteger rows = (_items.count + columns - 1) / columns;

    return rows * VKTileHeight + (rows - 1) * VKTileGap;
}

- (void)setCounters:(NSArray *)items {
    _items = items;

    for (UIView *tile in _tiles) [tile removeFromSuperview];
    [_tiles removeAllObjects];

    for (NSUInteger i = 0; i < items.count; i++) {
        NSDictionary *item = [items objectAtIndex:i];

        UIButton *tile = [UIButton buttonWithType:UIButtonTypeCustom];
        tile.backgroundColor = [VKTheme headerTile];
        tile.layer.cornerRadius = 4.0;

        // Номер плитки хранится со сдвигом, а подписи внутри неё помечены
        // числами поменьше. Это не причуда: viewWithTag: возвращает и сам
        // вид, если тег совпал, — и плитка с тегом 1 на запрос своей
        // подписи отдавала себя же. Раскладка после этого ставила плитке
        // рамку подписи, и число уезжало поверх слова.
        tile.tag = 100 + (NSInteger)i;
        [tile addTarget:self action:@selector(tapped:)
       forControlEvents:UIControlEventTouchUpInside];

        long long value = [[item objectForKey:@"value"] longLongValue];

        UILabel *number = [[UILabel alloc] initWithFrame:CGRectZero];
        number.text = VKFormatCount(value);
        number.font = [UIFont boldSystemFontOfSize:20.0];
        number.textColor = [UIColor whiteColor];
        number.textAlignment = NSTextAlignmentCenter;
        number.backgroundColor = [UIColor clearColor];
        number.tag = 1;   // ищется только внутри плитки
        [tile addSubview:number];

        NSString *caption = [item objectForKey:@"caption"];

        UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.text = [caption uppercaseString];
        label.font = [UIFont systemFontOfSize:10.0];
        label.textColor = [VKTheme headerSecondaryText];
        label.textAlignment = NSTextAlignmentCenter;
        label.backgroundColor = [UIColor clearColor];
        label.tag = 2;
        [tile addSubview:label];

        [self addSubview:tile];
        [_tiles addObject:tile];
    }

    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.bounds.size.width;
    if (width < 1.0 || _tiles.count == 0) return;

    NSUInteger columns = [self columnsForWidth:width];
    CGFloat tileWidth = (width - (columns - 1) * VKTileGap) / columns;

    for (NSUInteger i = 0; i < _tiles.count; i++) {
        UIView *tile = [_tiles objectAtIndex:i];

        NSUInteger column = i % columns;
        NSUInteger row = i / columns;

        tile.frame = CGRectMake(column * (tileWidth + VKTileGap),
                                row * (VKTileHeight + VKTileGap),
                                tileWidth, VKTileHeight);

        UILabel *number = (UILabel *)[tile viewWithTag:1];
        UILabel *label = (UILabel *)[tile viewWithTag:2];

        number.frame = CGRectMake(2, 8, tileWidth - 4, 24);
        label.frame = CGRectMake(2, 34, tileWidth - 4, 12);
    }
}

- (void)tapped:(UIButton *)tile {
    if (self.onTap == nil) return;

    NSUInteger index = (NSUInteger)(tile.tag - 100);
    if (index >= _items.count) return;

    NSString *what = [[_items objectAtIndex:index] objectForKey:@"tag"];
    if (what != nil) self.onTap(what);
}

@end
