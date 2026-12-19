//
//  VKGroupedCell.m
//

#import "VKGroupedCell.h"

/// Поле от рамки блока до подписей — как у сгруппированных таблиц iOS 6.
static const CGFloat VKGroupedPadding = 10.0;

@implementation VKGroupedCell

- (void)setBlockInset:(CGFloat)blockInset {
    _blockInset = blockInset;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    if (_blockInset <= 0) return;

    CGFloat pad = _blockInset + VKGroupedPadding;
    CGFloat right = self.bounds.size.width - pad;       // в координатах ячейки

    UIView *accessory = self.accessoryView;
    if (accessory != nil) {
        CGRect frame = accessory.frame;
        frame.origin.x = right - frame.size.width;
        accessory.frame = frame;
        right = frame.origin.x - 8.0;
    }

    // Подписи лежат в contentView — переводим границы в его координаты.
    CGFloat shift = self.contentView.frame.origin.x;
    CGFloat left = pad - shift;
    right -= shift;

    UILabel *text = self.textLabel;
    UILabel *detail = self.detailTextLabel;

    CGFloat textNeed = ceilf([text.text sizeWithFont:text.font].width);
    CGFloat detailRight = right;

    if (detail.text.length > 0) {
        CGFloat detailNeed = ceilf([detail.text sizeWithFont:detail.font].width);

        // Значение уступает подписи: подпись короткая и всегда нужна
        // целиком, а длинное значение пусть обрезается.
        CGFloat room = detailRight - (left + textNeed + 10.0);
        CGFloat width = MAX(0.0, MIN(detailNeed, room));

        CGRect frame = detail.frame;
        frame.origin.x = detailRight - width;
        frame.size.width = width;
        detail.frame = frame;

        right = frame.origin.x - 10.0;
    }

    CGRect frame = text.frame;
    frame.origin.x = left;
    frame.size.width = MAX(0.0, MIN(textNeed, right - left));
    text.frame = frame;
}

@end
