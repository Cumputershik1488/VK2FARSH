//
//  VKMessageCell.m
//

#import "VKMessageCell.h"
#import "VKVideoOverlayView.h"
#import "VKMessage.h"
#import "VKAttachment.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKImageLoader.h"
#import "VKFormat.h"

static const CGFloat VKBubblePadding = 10.0;     // поля внутри пузыря
static const CGFloat VKBubbleMargin = 10.0;      // от края экрана до пузыря
static const CGFloat VKBubbleTail = 8.0;         // хвостик
static const CGFloat VKAvatarSide = 32.0;
static const CGFloat VKRowHeight = 44.0;         // строка вложения
static const CGFloat VKQuoteHeight = 34.0;       // пересланное или ответ
static const CGFloat VKTimeHeight = 15.0;
static const CGFloat VKStickerSide = 128.0;
static const CGFloat VKServiceHeight = 34.0;
static const CGFloat VKGridGap = 2.0;            // щель между снимками в сетке

/**
 * Сетка снимков — как во «ВКонтакте» и в «Ловите»: два столбца.
 *
 * Раньше из нескольких снимков показывался первый, а остальные шли
 * строчками «Фотография», и сообщение из пяти снимков выглядело списком
 * непонятно чего. Смотреть их всё равно открывают все подряд, значит
 * и показывать надо все.
 *
 * Плитки квадратные: снимки в одном сообщении бывают любых пропорций,
 * и сетка из разновысоких прямоугольников превращается в лесенку.
 * Последний в нечётном наборе занимает ряд целиком — дырка справа
 * выглядела бы поломкой раскладки.
 */
static CGFloat VKGridHeight(int count, CGFloat width) {
    if (count < 2) return 0.0;

    CGFloat tile = (width - VKGridGap) / 2.0;
    int rows = (count + 1) / 2;

    return rows * tile + (rows - 1) * VKGridGap;
}

static CGRect VKGridTileFrame(int index, int count, CGFloat width) {
    CGFloat tile = (width - VKGridGap) / 2.0;
    CGFloat y = (index / 2) * (tile + VKGridGap);

    if (index == count - 1 && (count % 2) == 1) {
        return CGRectMake(0, y, width, tile);
    }

    return CGRectMake((index % 2) * (tile + VKGridGap), y, tile, tile);
}

/// Сколько снимков сообщения пойдёт в сетку. Меньше двух — сетки нет:
/// один снимок показывается крупно и в своих пропорциях.
static int VKGridCount(VKMessage *message) {
    int count = 0;

    for (NSUInteger i = 0; i < message.attachments.count; i++) {
        VKAttachment *attachment = [message.attachments objectAtIndex:i];
        if ([attachment showsInPhotoGrid]) count++;
    }

    return count >= 2 ? count : 0;
}

/// Разбор сообщения на составляющие. Считается дважды — при опросе высоты
/// и при сборке ячейки, — поэтому вынесен в отдельную функцию: два разных
/// расчёта разъехались бы при первой же правке.
typedef struct {
    CGFloat bubbleWidth;
    CGFloat textHeight;
    CGFloat imageHeight;
    CGFloat imageWidth;
    CGFloat rowsHeight;
    CGFloat gridHeight;
    int gridCount;
    CGFloat quoteHeight;
    CGFloat senderHeight;
    CGFloat total;
    int rows;              // сколько строк-вложений
    BOOL sticker;
} VKMessageLayout;

@interface VKBubbleView : UIView
@property (nonatomic, assign) BOOL outgoing;
@property (nonatomic, strong) UIColor *fill;
@end

@implementation VKBubbleView

/// Пузырь рисуется, а не собирается из растянутой картинки: своей картинки
/// пришлось бы держать три штуки на три плотности экрана, а рисование
/// одного скруглённого прямоугольника с хвостиком дешевле, чем кажется.
- (void)drawRect:(CGRect)rect {
    if ([VKTheme skeuomorphic]) {
        [self drawEmbossed];
        return;
    }

    CGRect body = CGRectMake(self.outgoing ? 0 : VKBubbleTail, 0,
                             self.bounds.size.width - VKBubbleTail,
                             self.bounds.size.height);

    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:6.0];

    // Хвостик — треугольник у нижнего угла со стороны собеседника.
    UIBezierPath *tail = [UIBezierPath bezierPath];
    CGFloat bottom = self.bounds.size.height;

    if (self.outgoing) {
        [tail moveToPoint:CGPointMake(body.size.width - 6, bottom - 14)];
        [tail addLineToPoint:CGPointMake(body.size.width + VKBubbleTail, bottom)];
        [tail addLineToPoint:CGPointMake(body.size.width - 6, bottom)];
    } else {
        [tail moveToPoint:CGPointMake(VKBubbleTail + 6, bottom - 14)];
        [tail addLineToPoint:CGPointMake(0, bottom)];
        [tail addLineToPoint:CGPointMake(VKBubbleTail + 6, bottom)];
    }
    [tail closePath];
    [path appendPath:tail];

    [self.fill setFill];
    [path fill];
}

/**
 * Пузырь в духе iOS 6: тень снизу, градиент сверху вниз, рамка
 * и блик по верхнему краю — как в «Сообщениях» тех лет (и в «Ловите»,
 * MAXTheme.m, applyBubbleStyleTo:outgoing:).
 *
 * Рисуется, а не собирается слоями: тень у слоя без shadowPath считается
 * по содержимому, отрисовкой мимо экрана на каждый пузырь, и на iPhone 4
 * это видно по прокрутке. Здесь же тень — один проход того же пути.
 *
 * Нижняя точка оставлена под тень: вид обрезает всё за своими краями.
 */
- (void)drawEmbossed {
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height - 1.0;   // точка под тень

    UIBezierPath *path = [VKBubbleView embossedOutlineWidth:width height:height];

    // Свой пузырь — зеркало чужого: хвостик справа.
    if (self.outgoing) {
        CGAffineTransform mirror = CGAffineTransformMakeTranslation(width, 0);
        mirror = CGAffineTransformScale(mirror, -1.0, 1.0);
        [path applyTransform:mirror];
    }

    // Тень — тот же путь, залитый со смещением.
    CGContextSaveGState(context);
    CGContextSetShadowWithColor(context, CGSizeMake(0, 1.0), 1.0,
                                [UIColor colorWithWhite:0.0 alpha:0.22].CGColor);
    [self.fill setFill];
    [path fill];
    CGContextRestoreGState(context);

    // Градиент поверх заливки — светлее вверху, темнее внизу.
    CGContextSaveGState(context);
    [path addClip];

    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    NSArray *colors = [NSArray arrayWithObjects:
                       (id)[VKTheme color:self.fill shiftedBy:0.05].CGColor,
                       (id)[VKTheme color:self.fill shiftedBy:-0.04].CGColor, nil];
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, 0), CGPointMake(0, height), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);

    // Блик: светлая линия вдоль верхнего края, на точку внутрь.
    CGFloat left = self.outgoing ? 1.5 : VKBubbleTail + 1.5;
    UIBezierPath *gloss = [UIBezierPath bezierPathWithRoundedRect:
                           CGRectMake(left, 1.5, width - VKBubbleTail - 3.0, 20.0)
                                                     cornerRadius:8.0];
    [[UIColor colorWithWhite:1.0 alpha:0.55] setStroke];
    gloss.lineWidth = 1.0;
    CGContextClipToRect(context, CGRectMake(0, 0, width, 10.0));
    [gloss stroke];

    CGContextRestoreGState(context);

    [[VKTheme color:self.fill shiftedBy:-0.22] setStroke];
    path.lineWidth = 1.0;
    [path stroke];
}

/**
 * Контур пузыря с хвостиком — одной линией.
 *
 * Раньше хвостик был отдельным треугольником, приложенным к скруглённому
 * прямоугольнику. Для заливки это всё равно, а обводка шла по обоим
 * контурам: внутри хвостика оставалась дуга угла и косая черта — «кривой
 * треугольник». Здесь нижний левый угол сам вытянут в хвостик, как
 * в «Сообщениях» iOS 6: нижний край уходит влево к острию, а от него
 * плавно поднимается к боковой стенке.
 *
 * Рисуется для чужого пузыря (хвостик слева); свой — зеркало.
 */
+ (UIBezierPath *)embossedOutlineWidth:(CGFloat)width height:(CGFloat)height {
    CGFloat r = 9.0;
    CGFloat x0 = VKBubbleTail + 0.5;
    CGFloat x1 = width - 0.5;
    CGFloat y0 = 0.5;
    CGFloat y1 = height - 0.5;
    CGFloat tip = 1.0;

    UIBezierPath *path = [UIBezierPath bezierPath];

    [path moveToPoint:CGPointMake(x0 + r, y0)];
    [path addLineToPoint:CGPointMake(x1 - r, y0)];
    [path addArcWithCenter:CGPointMake(x1 - r, y0 + r) radius:r
                startAngle:(CGFloat)(-M_PI_2) endAngle:0 clockwise:YES];
    [path addLineToPoint:CGPointMake(x1, y1 - r)];
    [path addArcWithCenter:CGPointMake(x1 - r, y1 - r) radius:r
                startAngle:0 endAngle:(CGFloat)M_PI_2 clockwise:YES];

    // Нижний край — к острию хвостика.
    [path addLineToPoint:CGPointMake(x0 + 10.0, y1)];
    [path addQuadCurveToPoint:CGPointMake(tip, y1) controlPoint:CGPointMake(x0 + 2.0, y1)];

    // От острия — плавно вверх к боковой стенке.
    [path addQuadCurveToPoint:CGPointMake(x0, y1 - 12.0) controlPoint:CGPointMake(x0 - 1.0, y1 - 2.0)];

    [path addLineToPoint:CGPointMake(x0, y0 + r)];
    [path addArcWithCenter:CGPointMake(x0 + r, y0 + r) radius:r
                startAngle:(CGFloat)M_PI endAngle:(CGFloat)(3.0 * M_PI_2) clockwise:YES];
    [path closePath];

    return path;
}

@end

@implementation VKMessageCell {
    VKBubbleView *_bubble;
    NSMutableArray *_tiles;       // плитки сетки снимков
    UILabel *_text;
    UILabel *_time;
    UILabel *_quote;
    UILabel *_sender;
    UIImageView *_avatar;
    UIImageView *_picture;
    VKVideoOverlayView *_videoOverlay;
    UILabel *_service;
    NSMutableArray *_rowViews;
    NSInteger _pictureIndex;      // чьё превью нарисовано в пузыре
    VKMessage *_message;
}

#pragma mark - Расчёт

+ (VKMessageLayout)layoutForMessage:(VKMessage *)message
                              width:(CGFloat)width
                         showSender:(BOOL)showSender {
    VKMessageLayout layout;
    memset(&layout, 0, sizeof(layout));

    if (message.serviceText.length > 0) {
        layout.total = VKServiceHeight;
        return layout;
    }

    // Стикер живёт без пузыря: у ВКонтакте он просто картинка на фоне.
    if (message.attachments.count == 1) {
        VKAttachment *only = [message.attachments objectAtIndex:0];
        if (only.type == VKAttachmentTypeSticker && message.text.length == 0) {
            layout.sticker = YES;
            layout.total = VKStickerSide + 20.0;
            return layout;
        }
    }

    /*
     * Предел ширины пузыря — доля экрана, а не круглые 280 точек.
     *
     * На iPhone разницы нет: 320 точек минус поля дают те же 240. А вот
     * на iPad пузыри по 280 точек выстраивались узкой полоской у правого
     * края, и две трети экрана оставались пустыми — это первое, что видно
     * на живом устройстве.
     */
    CGFloat roomy = MAX(280.0, MIN(width * 0.62, 480.0));
    CGFloat maxBubble = MIN(width - VKBubbleMargin * 2 - 60.0, roomy);
    if (showSender) maxBubble -= VKAvatarSide + 6.0;

    CGFloat inner = maxBubble - VKBubblePadding * 2 - VKBubbleTail;
    CGFloat height = VKBubblePadding;

    if (showSender) {
        layout.senderHeight = 16.0;
        height += layout.senderHeight;
    }

    if (message.replyPreview.length > 0 || message.forwardedPreview.length > 0) {
        layout.quoteHeight = VKQuoteHeight;
        height += VKQuoteHeight;
    }

    if (message.text.length > 0) {
        CGSize size = [message.text sizeWithFont:[VKTheme bodyFont]
                               constrainedToSize:CGSizeMake(inner, 10000)
                                   lineBreakMode:NSLineBreakByWordWrapping];
        layout.textHeight = size.height;
        height += size.height + 2.0;
    }

    // Несколько снимков — сеткой, один — крупно. Всё остальное
    // (запись, статья, музыка) идёт прежним порядком.
    layout.gridCount = VKGridCount(message);

    if (layout.gridCount > 0) {
        layout.gridHeight = VKGridHeight(layout.gridCount, inner);
        height += layout.gridHeight + 4.0;
    }

    for (NSUInteger i = 0; i < message.attachments.count; i++) {
        VKAttachment *attachment = [message.attachments objectAtIndex:i];

        // Снимки сетки уже посчитаны — второй раз они не нужны ни строкой,
        // ни крупной картинкой.
        if (layout.gridCount > 0 && [attachment showsInPhotoGrid]) continue;

        // Тот же список видов, что и в ленте: решает само вложение.
        // Стикер здесь не в счёт — он рисуется вместо пузыря целиком.
        BOOL picture = [attachment showsAsPicture]
                       && attachment.type != VKAttachmentTypeSticker;

        if (picture && layout.imageHeight == 0) {
            CGFloat ratio = 0.75;
            if (attachment.previewWidth > 0 && attachment.previewHeight > 0) {
                ratio = attachment.previewHeight / attachment.previewWidth;
            }

            layout.imageWidth = inner;
            layout.imageHeight = MIN(inner * ratio, [attachment maximumPictureHeight]);
            height += layout.imageHeight + 4.0;

            // Под картинкой нужна ещё и строка с названием — у всего,
            // кроме самого снимка. У записи её нет: название
            // и длительность лежат прямо на кадре, а посередине кадра
            // стоит кнопка (см. VKVideoOverlayView.h).
            if (attachment.type != VKAttachmentTypePhoto
                && attachment.type != VKAttachmentTypeGraffiti
                && ![attachment showsAsVideoFrame]) {
                layout.rows++;
            }
        } else {
            layout.rows++;
        }
    }

    if (layout.rows > 0) {
        layout.rowsHeight = VKRowHeight * layout.rows;
        height += layout.rowsHeight;
    }

    height += VKTimeHeight + VKBubblePadding;

    layout.bubbleWidth = maxBubble;
    layout.total = MAX(height, 40.0) + 6.0;

    return layout;
}

+ (CGFloat)heightForMessage:(VKMessage *)message width:(CGFloat)width {
    // showSender влияет на ширину пузыря, поэтому высота считается
    // с тем же значением, что потом придёт в fillWithMessage:. Признак
    // лежит в самом сообщении: в личной переписке автор и так известен.
    BOOL showSender = !message.outgoing && message.peerId > 2000000000;
    VKMessageLayout layout = [self layoutForMessage:message width:width showSender:showSender];
    return layout.total;
}

#pragma mark - Сборка

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self == nil) return nil;

    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    _rowViews = [NSMutableArray array];
    _tiles = [NSMutableArray array];

    _bubble = [[VKBubbleView alloc] initWithFrame:CGRectZero];
    _bubble.backgroundColor = [UIColor clearColor];
    [self.contentView addSubview:_bubble];

    _sender = [[UILabel alloc] initWithFrame:CGRectZero];
    _sender.font = [UIFont boldSystemFontOfSize:12.0];
    _sender.textColor = [VKTheme linkText];
    _sender.backgroundColor = [UIColor clearColor];
    [_bubble addSubview:_sender];

    _quote = [[UILabel alloc] initWithFrame:CGRectZero];
    _quote.font = [UIFont italicSystemFontOfSize:13.0];
    _quote.textColor = [VKTheme secondaryText];
    _quote.numberOfLines = 2;
    _quote.backgroundColor = [UIColor clearColor];
    [_bubble addSubview:_quote];

    _text = [[UILabel alloc] initWithFrame:CGRectZero];
    _text.font = [VKTheme bodyFont];
    _text.textColor = [VKTheme primaryText];
    _text.numberOfLines = 0;
    _text.backgroundColor = [UIColor clearColor];
    [_bubble addSubview:_text];

    _picture = [[UIImageView alloc] initWithFrame:CGRectZero];
    _picture.contentMode = UIViewContentModeScaleAspectFill;
    _picture.clipsToBounds = YES;
    _picture.userInteractionEnabled = YES;
    [_bubble addSubview:_picture];

    // Слой кладётся на саму картинку, а не рядом: тогда он живёт в её
    // координатах и не может от неё отъехать.
    _videoOverlay = [[VKVideoOverlayView alloc] initWithFrame:CGRectZero];
    _videoOverlay.hidden = YES;
    [_picture addSubview:_videoOverlay];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(pictureTapped)];
    [_picture addGestureRecognizer:tap];

    // Долгое нажатие по пузырю — меню действий. Распознаватель висит
    // на пузыре, а не на всей ячейке: иначе он срабатывал бы и на пустом
    // месте рядом с сообщением.
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc]
                                          initWithTarget:self action:@selector(held:)];
    _bubble.userInteractionEnabled = YES;
    [_bubble addGestureRecognizer:hold];

    _time = [[UILabel alloc] initWithFrame:CGRectZero];
    _time.font = [UIFont systemFontOfSize:11.0];
    _time.textColor = [VKTheme secondaryText];
    _time.textAlignment = NSTextAlignmentRight;
    _time.backgroundColor = [UIColor clearColor];
    [_bubble addSubview:_time];

    _avatar = [[UIImageView alloc] initWithFrame:CGRectZero];
    _avatar.contentMode = UIViewContentModeScaleAspectFill;
    _avatar.clipsToBounds = YES;
    _avatar.layer.cornerRadius = VKAvatarSide / 2.0;
    _avatar.hidden = YES;
    [self.contentView addSubview:_avatar];

    _service = [[UILabel alloc] initWithFrame:CGRectZero];
    _service.font = [VKTheme smallFont];
    _service.textColor = [VKTheme secondaryText];
    _service.textAlignment = NSTextAlignmentCenter;
    _service.backgroundColor = [UIColor clearColor];
    _service.hidden = YES;
    [self.contentView addSubview:_service];

    return self;
}

/**
 * Плитка сетки. Заводятся по мере надобности и живут дальше вместе
 * с ячейкой: таблица переиспользует ячейки, и создавать десяток видов
 * на каждое появление сообщения на экране нельзя.
 */
- (UIImageView *)tileAtIndex:(NSUInteger)index {
    while (_tiles.count <= index) {
        UIImageView *tile = [[UIImageView alloc] initWithFrame:CGRectZero];
        tile.contentMode = UIViewContentModeScaleAspectFill;
        tile.clipsToBounds = YES;
        tile.backgroundColor = [VKTheme placeholderBackground];
        tile.userInteractionEnabled = YES;
        tile.hidden = YES;

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                       initWithTarget:self action:@selector(tileTapped:)];
        [tile addGestureRecognizer:tap];

        [_bubble addSubview:tile];
        [_tiles addObject:tile];
    }

    return [_tiles objectAtIndex:index];
}

/// В метке плитки — номер вложения: по нему открывается просмотрщик,
/// и в нём уже листаются соседние снимки того же сообщения.
- (void)tileTapped:(UITapGestureRecognizer *)recognizer {
    if (self.onAttachmentTap != nil) self.onAttachmentTap(recognizer.view.tag);
}

- (void)pictureTapped {
    if (self.onAttachmentTap == nil || _message == nil) return;

    // Открывается ровно то вложение, чья картинка нарисована. Раньше
    // здесь искалась первая фотография — и нажатие на кадр видеозаписи
    // или на обложку статьи не делало ничего.
    if (_pictureIndex >= 0 && _pictureIndex < (NSInteger)_message.attachments.count) {
        self.onAttachmentTap(_pictureIndex);
        return;
    }

    for (NSUInteger i = 0; i < _message.attachments.count; i++) {
        VKAttachment *attachment = [_message.attachments objectAtIndex:i];

        if ([attachment showsAsPicture]) {
            self.onAttachmentTap((NSInteger)i);
            return;
        }
    }
}

- (void)held:(UILongPressGestureRecognizer *)recognizer {
    // Только начало: за одно нажатие распознаватель присылает несколько
    // состояний, и меню открылось бы дважды.
    if (recognizer.state != UIGestureRecognizerStateBegan) return;
    if (self.onLongPress != nil) self.onLongPress();
}

- (void)rowTapped:(UIControl *)row {
    if (self.onAttachmentTap != nil) self.onAttachmentTap(row.tag);
}

#pragma mark - Наполнение

- (void)fillWithMessage:(VKMessage *)message
             senderName:(NSString *)senderName
            senderPhoto:(NSString *)senderPhoto
             showSender:(BOOL)showSender {
    _message = message;

    _pictureIndex = -1;

    for (UIView *row in _rowViews) [row removeFromSuperview];
    [_rowViews removeAllObjects];

    // Служебное сообщение — строка посередине, без пузыря.
    if (message.serviceText.length > 0) {
        _service.hidden = NO;
        _service.text = message.serviceText;
        _bubble.hidden = YES;
        _avatar.hidden = YES;
        return;
    }

    _service.hidden = YES;
    _bubble.hidden = NO;

    VKMessageLayout layout = [[self class] layoutForMessage:message
                                                      width:self.contentView.bounds.size.width
                                                 showSender:showSender];

    _bubble.outgoing = message.outgoing;
    _bubble.fill = message.outgoing ? [VKTheme outgoingBubble] : [VKTheme incomingBubble];

    // Пока сообщение не подтверждено сервером, пузырь бледнее — так видно,
    // что оно ещё в пути, и понятно, почему его нельзя удалить.
    _bubble.alpha = message.sending ? 0.6 : 1.0;
    [_bubble setNeedsDisplay];

    _sender.text = showSender ? senderName : nil;
    _sender.hidden = !showSender;

    _avatar.hidden = !showSender;
    if (showSender) {
        [VKImageLoader loadURL:senderPhoto
                     intoImage:_avatar
                   placeholder:[VKTheme avatarPlaceholder]];
    }

    NSString *quote = message.replyPreview.length > 0
        ? message.replyPreview : message.forwardedPreview;

    _quote.text = quote;
    _quote.hidden = (quote.length == 0);

    _text.text = message.text;
    _text.hidden = (message.text.length == 0);

    NSString *time = VKFormatTime(message.date);
    if (message.failed) time = [@"не отправлено · " stringByAppendingString:time];
    _time.text = time;

    // Стикер: ни пузыря, ни времени внутри — просто картинка.
    if (layout.sticker) {
        VKAttachment *sticker = [message.attachments objectAtIndex:0];
        _picture.hidden = NO;
        [VKImageLoader loadURL:sticker.previewURL intoImage:_picture placeholder:nil];
        _bubble.hidden = YES;
        [self setNeedsLayout];
        return;
    }

    _picture.hidden = YES;
    _videoOverlay.hidden = YES;

    for (UIImageView *tile in _tiles) {
        tile.hidden = YES;
        tile.image = nil;
    }

    NSUInteger tile = 0;

    for (NSUInteger i = 0; i < message.attachments.count; i++) {
        VKAttachment *attachment = [message.attachments objectAtIndex:i];

        if (layout.gridCount > 0 && [attachment showsInPhotoGrid]) {
            UIImageView *view = [self tileAtIndex:tile++];

            view.hidden = NO;
            view.tag = (NSInteger)i;
            [VKImageLoader loadURL:attachment.previewURL intoImage:view placeholder:nil];
            continue;
        }

        // Тот же список видов, что и в ленте: решает само вложение.
        // Стикер здесь не в счёт — он рисуется вместо пузыря целиком.
        BOOL picture = [attachment showsAsPicture]
                       && attachment.type != VKAttachmentTypeSticker;

        if (picture && _picture.hidden) {
            _picture.hidden = NO;
            _pictureIndex = (NSInteger)i;

            [VKImageLoader loadURL:attachment.previewURL intoImage:_picture placeholder:nil];

            if ([attachment showsAsVideoFrame]) {
                _videoOverlay.hidden = NO;
                [_videoOverlay setTitle:attachment.title duration:attachment.duration];
            } else if (attachment.type != VKAttachmentTypePhoto
                       && attachment.type != VKAttachmentTypeGraffiti) {
                [_rowViews addObject:[self buildRowForAttachment:attachment index:(NSInteger)i]];
            }
            continue;
        }

        [_rowViews addObject:[self buildRowForAttachment:attachment index:(NSInteger)i]];
    }

    [self setNeedsLayout];
}

/// Строка вложения: значок, название, подпись. Ею показываются музыка,
/// видео, документы и всё, для чего нет своей картинки.
- (UIControl *)buildRowForAttachment:(VKAttachment *)attachment index:(NSInteger)index {
    UIControl *row = [[UIControl alloc] initWithFrame:CGRectZero];
    row.tag = index;
    [row addTarget:self action:@selector(rowTapped:)
  forControlEvents:UIControlEventTouchUpInside];

    NSString *iconName = [attachment iconName];

    UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 6, 32, 32)];
    icon.image = [VKIcons iconNamed:iconName size:28.0 color:[VKTheme blue]];
    icon.contentMode = UIViewContentModeCenter;
    [row addSubview:icon];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
    title.font = [UIFont boldSystemFontOfSize:13.0];
    title.textColor = [VKTheme primaryText];
    title.backgroundColor = [UIColor clearColor];
    title.text = attachment.title.length > 0 ? attachment.title : [attachment summary];
    title.tag = 101;
    [row addSubview:title];

    UILabel *subtitle = [[UILabel alloc] initWithFrame:CGRectZero];
    subtitle.font = [VKTheme smallFont];
    subtitle.textColor = [VKTheme secondaryText];
    subtitle.backgroundColor = [UIColor clearColor];
    subtitle.text = attachment.subtitle;
    subtitle.tag = 102;
    [row addSubview:subtitle];

    [_bubble addSubview:row];
    return row;
}

#pragma mark - Раскладка

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.contentView.bounds.size.width;
    CGFloat height = self.contentView.bounds.size.height;

    if (!_service.hidden) {
        _service.frame = CGRectMake(10, 8, width - 20, 20);
        return;
    }

    BOOL showSender = !_avatar.hidden;

    VKMessageLayout layout = [[self class] layoutForMessage:_message
                                                      width:width
                                                 showSender:showSender];

    if (layout.sticker) {
        CGFloat x = _message.outgoing ? width - VKBubbleMargin - VKStickerSide : VKBubbleMargin;
        _picture.frame = CGRectMake(x, 8, VKStickerSide, VKStickerSide);
        return;
    }

    CGFloat bubbleHeight = layout.total - 6.0;
    CGFloat bubbleLeft;

    if (_message.outgoing) {
        bubbleLeft = width - VKBubbleMargin - layout.bubbleWidth;
    } else {
        bubbleLeft = VKBubbleMargin + (showSender ? VKAvatarSide + 6.0 : 0.0);
    }

    _bubble.frame = CGRectMake(bubbleLeft, 3, layout.bubbleWidth, bubbleHeight);

    if (showSender) {
        _avatar.frame = CGRectMake(VKBubbleMargin, height - VKAvatarSide - 4,
                                   VKAvatarSide, VKAvatarSide);
    }

    CGFloat inner = layout.bubbleWidth - VKBubblePadding * 2 - VKBubbleTail;
    CGFloat left = VKBubblePadding + (_message.outgoing ? 0 : VKBubbleTail);
    CGFloat y = VKBubblePadding;

    if (showSender) {
        _sender.frame = CGRectMake(left, y, inner, layout.senderHeight);
        y += layout.senderHeight;
    }

    if (!_quote.hidden) {
        _quote.frame = CGRectMake(left, y, inner, layout.quoteHeight - 4);
        y += layout.quoteHeight;
    }

    if (!_text.hidden) {
        _text.frame = CGRectMake(left, y, inner, layout.textHeight);
        y += layout.textHeight + 2.0;
    }

    if (layout.gridCount > 0) {
        int placed = 0;

        for (NSUInteger i = 0; i < _tiles.count; i++) {
            UIImageView *tile = [_tiles objectAtIndex:i];
            if (tile.hidden) continue;

            CGRect frame = VKGridTileFrame(placed++, layout.gridCount, inner);
            frame.origin.x += left;
            frame.origin.y += y;

            tile.frame = frame;
        }

        y += layout.gridHeight + 4.0;
    }

    if (!_picture.hidden) {
        _picture.frame = CGRectMake(left, y, layout.imageWidth, layout.imageHeight);
        _videoOverlay.frame = _picture.bounds;
        y += layout.imageHeight + 4.0;
    }

    for (NSUInteger i = 0; i < _rowViews.count; i++) {
        UIView *row = [_rowViews objectAtIndex:i];
        row.frame = CGRectMake(left, y, inner, VKRowHeight);

        UILabel *title = (UILabel *)[row viewWithTag:101];
        UILabel *subtitle = (UILabel *)[row viewWithTag:102];

        title.frame = CGRectMake(38, 6, inner - 38, 18);
        subtitle.frame = CGRectMake(38, 24, inner - 38, 14);

        y += VKRowHeight;
    }

    _time.frame = CGRectMake(left, bubbleHeight - VKBubblePadding - VKTimeHeight + 2,
                             inner, VKTimeHeight);
}

@end
