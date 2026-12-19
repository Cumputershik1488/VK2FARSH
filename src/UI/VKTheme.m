//
//  VKTheme.m
//

#import "VKTheme.h"
#import "VKIcons.h"
#import "VKSettings.h"
#import "VKGroupedCell.h"

static UIColor *VKColor(int hex) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0
                           green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0
                           alpha:1.0];
}

@implementation VKTheme

#pragma mark - Цвета

// Числа не придуманы: это палитра нашего же клиента под Windows Phone 8.1
// (VKClient/App.xaml). Там она разложена по ступеням — Gray050…Gray900,
// Blue050…Blue900, GrayBlue050…GrayBlue900, — и весь клиент собран из них.
// Взяв те же значения, мы получаем не «похоже», а ровно тот же вид.
+ (UIColor *)blue               { return VKColor(0x4774A8); }   // Blue350
+ (UIColor *)darkBlue           { return VKColor(0x42668F); }   // Blue500
+ (UIColor *)lightBlue          { return VKColor(0xE1E8EF); }
+ (UIColor *)listBackground     { return [UIColor whiteColor]; }
+ (UIColor *)pageBackground     { return VKColor(0xEBEDF0); }   // Gray050
+ (UIColor *)separator          { return VKColor(0xDFE2E6); }   // Gray100
+ (UIColor *)primaryText        { return VKColor(0x2C2D2E); }   // Gray800
+ (UIColor *)secondaryText      { return VKColor(0x909499); }   // Gray400
+ (UIColor *)linkText           { return VKColor(0x5181B8); }   // Blue300
+ (UIColor *)placeholderBackground { return VKColor(0xDFE2E6); }

// Шапка страницы — ступени GrayBlue из той же палитры: 600 под фон,
// 700 под плитки, 500 под кнопки, 200 под подписи.
+ (UIColor *)headerBackground   { return VKColor(0x51647A); }   // GrayBlue600
+ (UIColor *)headerBottom       { return VKColor(0x435466); }   // GrayBlue700
+ (UIColor *)headerTile         { return VKColor(0x435466); }   // GrayBlue700
+ (UIColor *)headerButton       { return VKColor(0x61768F); }   // GrayBlue500
+ (UIColor *)headerSecondaryText { return VKColor(0x97B0CC); }  // GrayBlue200

+ (UIColor *)playerBackground        { return VKColor(0xE1E5E8); }
+ (UIColor *)playerPrimaryText       { return VKColor(0x51647A); }
+ (UIColor *)playerSecondaryText     { return VKColor(0x72808F); }
+ (UIColor *)playerArtworkBackground { return VKColor(0xD5D9DE); }
+ (UIColor *)playerArtworkGlyph      { return VKColor(0xCBD0D6); }
+ (UIColor *)playerSliderTrack       { return VKColor(0xC0C5CC); }
+ (UIColor *)miniPlayerBackground    { return VKColor(0x303B47); }

+ (UIColor *)chatBackground     { return VKColor(0xEBEDF0); }
// В духе iOS 6 чужие сообщения белые, как у ВКонтакте тех лет: объём
// им даёт рамка и градиент, и на светлом фоне белый пузырь читается.
+ (UIColor *)incomingBubble {
    return [VKSettings skeuomorphic] ? VKColor(0xFAFBFC) : VKColor(0xDCE6F2);
}
+ (UIColor *)outgoingBubble     { return VKColor(0xCBDDF0); }

#pragma mark - Шрифты

+ (UIFont *)titleFont        { return [UIFont systemFontOfSize:17.0]; }
+ (UIFont *)bodyFont         { return [UIFont systemFontOfSize:15.0]; }
+ (UIFont *)subtitleFont     { return [UIFont systemFontOfSize:14.0]; }
+ (UIFont *)smallFont        { return [UIFont systemFontOfSize:12.0]; }
+ (UIFont *)boldSubtitleFont { return [UIFont boldSystemFontOfSize:14.0]; }

#pragma mark - Размеры

+ (CGFloat)avatarSize          { return 48.0; }
+ (CGFloat)cellPadding         { return 12.0; }
+ (CGFloat)navigationBarHeight { return 44.0; }

#pragma mark - Полоса заголовка

/**
 * Синяя полоса на всех версиях.
 *
 * До iOS 7 цвет полосы задавался свойством tintColor, и система сама
 * подмешивала к нему блик. С iOS 7 tintColor стал цветом кнопок, а фоном
 * заведует barTintColor — и полоса стала полупрозрачной, отчего содержимое
 * под ней просвечивает.
 *
 * Прозрачность выключается намеренно: экраны здесь считают отступы сами,
 * а под полупрозрачной полосой пришлось бы ещё и угадывать, на сколько
 * содержимое уехало вверх.
 *
 * В духе iOS 6 полоса получает свою подложку — по макету Figma, на всех
 * системах: и на iOS 5–6, где раньше её рисовала сама система по tintColor.
 * Системный блик от tintColor у макета не выходит — там четыре точки
 * градиента и скруглённые верхние углы, как у iOS 6 под строкой состояния.
 *
 * С iOS 7 картинка высотой в 64 точки, а не 44: полоса лежит и под строкой
 * состояния, и картинку в 44 точки система кладёт в нижнюю часть, заливая
 * верх ровным цветом, — выходит ступенька на высоте 20 точек (MAXTheme.m,
 * navigationBarImageHeight). Верхние 20 точек — чёрные: строка состояния
 * у нас чёрная (Info.plist), и скруглённые углы полосы видны на ней,
 * как на iOS 6.
 */
+ (void)applyToNavigationBar:(UINavigationBar *)bar {
    if (bar == nil) return;

    BOOL classic = [self skeuomorphic];
    BOOL legacy = [self legacySystem];

    if ([bar respondsToSelector:@selector(setBarTintColor:)]) {
        bar.barTintColor = classic ? VKColor(0x3E6CAA) : [self blue];
        bar.tintColor = [UIColor whiteColor];
        bar.translucent = NO;
    } else {
        // На iOS 5–6 tintColor полосы красит и системные кнопки на ней:
        // цвет взят из середины градиента кнопок макета.
        bar.tintColor = classic ? VKColor(0x3A68A6) : [self blue];
    }

    if ([bar respondsToSelector:@selector(setBackgroundImage:forBarMetrics:)]) {
        UIImage *portrait = nil;
        UIImage *landscape = nil;

        if (classic) {
            portrait = [self classicBarImageHeight:(legacy ? 44.0 : 64.0)
                                             strip:(legacy ? 0.0 : 20.0)
                                           rounded:YES];

            // Лёжа строка состояния с iOS 8 прячется, и чёрная полоса
            // над скруглением повисла бы в воздухе, — поэтому скругление
            // остаётся только там, где строка состояния точно есть.
            landscape = [self classicBarImageHeight:32.0 strip:0.0 rounded:legacy];
        }

        // nil — «как было»: так снимается своя подложка при выключении.
        [bar setBackgroundImage:portrait forBarMetrics:UIBarMetricsDefault];
        [bar setBackgroundImage:landscape forBarMetrics:UIBarMetricsLandscapePhone];
    }

    // Тень под полосой — из макета (чёрная, 30 %, размытие 2). Своя тень
    // принимается только при своей подложке, и есть она с iOS 6.
    if ([bar respondsToSelector:@selector(setShadowImage:)]) {
        bar.shadowImage = classic ? [self classicBarShadow] : nil;
    }

    bar.titleTextAttributes = [self barTextAttributesWithColor:[UIColor whiteColor]
                                                          font:[UIFont boldSystemFontOfSize:
                                                                [self skeuomorphic] ? 20.0 : 18.0]
                                                      embossed:[self skeuomorphic]];
}

#pragma mark - Оформление в духе iOS 6

NSString *const VKThemeDidChangeNotification = @"VKThemeDidChange";

+ (BOOL)skeuomorphic {
    return [VKSettings skeuomorphic];
}

+ (void)setSkeuomorphic:(BOOL)on {
    if (on == [self skeuomorphic]) return;

    [VKSettings setSkeuomorphic:on];
    [self applyAppearance];

    NSLog(@"[VK2U/оформление] %@", on ? @"в духе iOS 6" : @"плоское");

    [[NSNotificationCenter defaultCenter] postNotificationName:VKThemeDidChangeNotification
                                                        object:nil];
}

+ (BOOL)legacySystem {
    return ![UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)];
}

+ (BOOL)drawsOwnChrome {
    return [self skeuomorphic] && ![self legacySystem];
}

+ (UIColor *)color:(UIColor *)color shiftedBy:(CGFloat)delta {
    CGFloat r = 0, g = 0, b = 0, a = 1;

    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat white = 0;
        if ([color getWhite:&white alpha:&a]) r = g = b = white;
    }

    return [UIColor colorWithRed:MIN(1.0, MAX(0.0, r + delta))
                           green:MIN(1.0, MAX(0.0, g + delta))
                            blue:MIN(1.0, MAX(0.0, b + delta))
                           alpha:a];
}

/**
 * Тень под подписью.
 *
 * С iOS 7 тень задаётся объектом NSShadow, а его на iOS 5 нет вовсе.
 * Сослаться на класс прямо нельзя: компоновщик запишет его в список
 * нужного, и на iOS 5 приложение не запустится (так уже было
 * с NSObject — см. Makefile). Поэтому класс берётся по имени, а ключ —
 * строкой: NSShadowAttributeName и есть @"NSShadow".
 */
static id VKShadowObject(UIColor *color, CGSize offset) {
    Class shadowClass = NSClassFromString(@"NSShadow");
    if (shadowClass == Nil) return nil;

    id shadow = [[shadowClass alloc] init];
    [shadow setShadowColor:color];
    [shadow setShadowOffset:offset];
    [shadow setShadowBlurRadius:0.0];

    return shadow;
}

/**
 * Подписи на полосе.
 *
 * Без оформления iOS 6 тень гасится: система по умолчанию рисует
 * подписи с тёмной тенью, в расчёте на глянцевую полосу. С ним тень
 * нужна — вдавленная, на точку вверх: именно так выглядели заголовки
 * тех лет. Ключи старые (UITextAttribute…) — их понимают все версии;
 * NSShadow добавляется только там, где он есть.
 */
+ (NSDictionary *)barTextAttributesWithColor:(UIColor *)color
                                        font:(UIFont *)font
                                    embossed:(BOOL)embossed {
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];

    [attributes setObject:color forKey:UITextAttributeTextColor];
    if (font != nil) [attributes setObject:font forKey:UITextAttributeFont];

    UIColor *shadow = embossed ? [UIColor colorWithWhite:0.0 alpha:0.35] : [UIColor clearColor];

    [attributes setObject:shadow forKey:UITextAttributeTextShadowColor];
    [attributes setObject:[NSValue valueWithUIOffset:UIOffsetMake(0, embossed ? -1.0 : 0.0)]
                   forKey:UITextAttributeTextShadowOffset];

    if (![self legacySystem]) {
        // С iOS 7 те же свойства и под новыми ключами — строками, а не
        // константами: NSFontAttributeName и соседи в SDK 9.3 числятся
        // за UIKit, а на iOS 5 их там нет, и ссылка на них сняла бы
        // приложение до запуска (как NSShadow выше).
        [attributes setObject:color forKey:@"NSColor"];
        if (font != nil) [attributes setObject:font forKey:@"NSFont"];

        if (embossed) {
            id object = VKShadowObject(shadow, CGSizeMake(0, -1.0));
            if (object != nil) [attributes setObject:object forKey:@"NSShadow"];
        }
    }

    return attributes;
}

/**
 * Растягиваемая картинка — именно растягиваемая, а не повторяемая.
 *
 * resizableImageWithCapInsets: без уточнения середину картинки
 * **повторяет** плиткой. Для ровной заливки это всё равно, а градиент
 * от этого ломается: подложка строки нарисована в 44 точки, строка
 * друзей — 64, и посреди строки градиент доходил до серого и начинался
 * заново с белого. Резкая полоса поперёк каждой строки — ровно то, что
 * было видно на всех списках.
 *
 * С iOS 6 режим задаётся явно — растягивать. На iOS 5 такого ключа нет,
 * и там берётся старый способ: он растягивает одну строку точек после
 * верхнего поля, а всё остальное рисует как есть. Градиент там
 * выходит чуть ровнее, но швов нет.
 */
+ (UIImage *)stretchable:(UIImage *)image insets:(UIEdgeInsets)caps {
    if ([image respondsToSelector:@selector(resizableImageWithCapInsets:resizingMode:)]) {
        return [image resizableImageWithCapInsets:caps resizingMode:UIImageResizingModeStretch];
    }

    return [image stretchableImageWithLeftCapWidth:(NSInteger)caps.left
                                      topCapHeight:(NSInteger)caps.top];
}

/// Прозрачная картинка. Ею снимаются системные подложки: nil для этого
/// не годится — он значит «вернуть как было», то есть ровно системную.
+ (UIImage *)clearImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1.0, 1.0), NO, 0.0);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static void VKFillGradient(CGContextRef context, UIColor *top, UIColor *bottom,
                           CGFloat from, CGFloat to) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    NSArray *colors = [NSArray arrayWithObjects:(id)top.CGColor, (id)bottom.CGColor, nil];
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);

    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, from), CGPointMake(0, to),
                                kCGGradientDrawsBeforeStartLocation
                                | kCGGradientDrawsAfterEndLocation);

    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
}

/// Градиент по нескольким цветам, расставленным через равные промежутки.
/// В макете Figma у полосы и кнопок по три-четыре точки, и двумя крайними
/// их не заменить: пропадает перелом, на котором и держится «стекло».
static void VKFillStops(CGContextRef context, NSArray *stops, CGFloat from, CGFloat to) {
    NSMutableArray *colors = [NSMutableArray arrayWithCapacity:stops.count];
    for (UIColor *color in stops) [colors addObject:(id)color.CGColor];

    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);

    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, from), CGPointMake(0, to),
                                kCGGradientDrawsBeforeStartLocation
                                | kCGGradientDrawsAfterEndLocation);

    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
}

/// Те же цвета, но светлее или темнее — для нажатого состояния.
static NSArray *VKShiftStops(NSArray *stops, CGFloat delta) {
    NSMutableArray *shifted = [NSMutableArray arrayWithCapacity:stops.count];
    for (UIColor *color in stops) [shifted addObject:[VKTheme color:color shiftedBy:delta]];
    return shifted;
}

+ (UIImage *)gradientFrom:(UIColor *)top
                       to:(UIColor *)bottom
                   height:(CGFloat)height
                     edge:(UIColor *)edge
                 atBottom:(BOOL)atBottom {
    CGFloat scale = [UIScreen mainScreen].scale;
    CGFloat hairline = 1.0 / scale;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1.0, height), YES, scale);
    CGContextRef context = UIGraphicsGetCurrentContext();

    // Переход плавный, без излома посередине: излом был бы точнее по духу,
    // но полоса бывает разной высоты (32 точки в альбомной), и растяжение
    // размазывало его в отчётливую полосу поперёк (MAXTheme.m).
    VKFillGradient(context, top, bottom, 0.0, height);

    if (edge != nil) {
        CGContextSetFillColorWithColor(context, edge.CGColor);
        CGContextFillRect(context, CGRectMake(0, atBottom ? height - hairline : 0, 1.0, hairline));
    }

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    // Тянется только середина: крайние строки с линией остаются как есть.
    return [self stretchable:image insets:UIEdgeInsetsMake(3.0, 0, 3.0, 0)];
}

+ (UIImage *)capsuleWithColor:(UIColor *)base
                       radius:(CGFloat)radius
                       height:(CGFloat)height
                      pressed:(BOOL)pressed {
    CGFloat width = radius * 2.0 + 2.0;

    UIColor *top = [self color:base shiftedBy:pressed ? -0.10 : 0.07];
    UIColor *bottom = [self color:base shiftedBy:pressed ? -0.02 : -0.09];
    UIColor *border = [self color:base shiftedBy:-0.28];

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(width, height), NO,
                                           [UIScreen mainScreen].scale);
    CGContextRef context = UIGraphicsGetCurrentContext();

    // Нижний отблеск — светлая линия на полточки ниже капсулы: кнопка
    // будто вдавлена в полосу. Рисуется первым, под самой капсулой.
    CGRect rect = CGRectMake(0.5, 0.5, width - 1.0, height - 1.5);
    UIBezierPath *glow = [UIBezierPath bezierPathWithRoundedRect:
                          CGRectOffset(rect, 0, 1.0) cornerRadius:radius];
    [[UIColor colorWithWhite:1.0 alpha:0.18] setStroke];
    glow.lineWidth = 1.0;
    [glow stroke];

    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius];

    CGContextSaveGState(context);
    [path addClip];
    VKFillGradient(context, top, bottom, 0.0, height);
    CGContextRestoreGState(context);

    [border setStroke];
    path.lineWidth = 1.0;
    [path stroke];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return [self stretchable:image insets:UIEdgeInsetsMake(radius, radius, radius, radius)];
}

/**
 * Кнопка полосы заголовка по макету Figma — прямоугольная или остроносая
 * «назад» (форма iOS 6, MAXTheme.m, skeuomorphicBackImagePressed).
 *
 * Из макета: градиент в четыре точки (#ACC1E0 → #164076) и тёмная рамка
 * (внутренняя тень во всю силу).
 */
+ (UIImage *)barCapsuleBack:(BOOL)back pressed:(BOOL)pressed {
    CGFloat height = 30.0, radius = 5.0;
    CGFloat arrow = back ? 10.0 : 0.0;
    CGFloat width = arrow + radius * 2.0 + 3.0;

    NSArray *stops = [NSArray arrayWithObjects:VKColor(0xACC1E0), VKColor(0x6C96CD),
                      VKColor(0x28599C), VKColor(0x164076), nil];
    if (pressed) stops = VKShiftStops(stops, -0.12);

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(width, height), NO,
                                           [UIScreen mainScreen].scale);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGFloat right = width - 0.5, topY = 0.5, bottomY = height - 0.5;
    UIBezierPath *path = nil;

    if (back) {
        path = [UIBezierPath bezierPath];
        [path moveToPoint:CGPointMake(arrow, topY)];
        [path addLineToPoint:CGPointMake(right - radius, topY)];
        [path addQuadCurveToPoint:CGPointMake(right, topY + radius) controlPoint:CGPointMake(right, topY)];
        [path addLineToPoint:CGPointMake(right, bottomY - radius)];
        [path addQuadCurveToPoint:CGPointMake(right - radius, bottomY) controlPoint:CGPointMake(right, bottomY)];
        [path addLineToPoint:CGPointMake(arrow, bottomY)];
        [path addLineToPoint:CGPointMake(0.5, (topY + bottomY) / 2.0)];
        [path closePath];
    } else {
        path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, topY, width - 1.0, bottomY - topY)
                                          cornerRadius:radius];
    }

    // Светлого отсвета вокруг, как в макете, здесь нет: на телефоне
    // он читался как белая обводка по всему краю кнопки. Только тонкая
    // тёмная рамка — как у кнопок самой iOS 6.
    CGContextSaveGState(context);
    [path addClip];
    VKFillStops(context, stops, topY, bottomY);
    CGContextRestoreGState(context);

    [[VKColor(0x10305A) colorWithAlphaComponent:0.8] setStroke];
    path.lineWidth = 1.0;
    [path stroke];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return [self stretchable:image insets:UIEdgeInsetsMake(radius + 1.0, arrow + radius + 1.0,
                                                           radius + 1.0, radius + 1.0)];
}

#pragma mark - Макет Figma

/**
 * Полоса заголовка по макету: градиент #C1D1E4 → #245493 в четыре точки,
 * блик по верху (две внутренние белые тени) и тёмная кромка снизу.
 *
 * Картинка шириной в два скругления и столбик между ними: тянется только
 * середина, и углы остаются круглыми при любой ширине экрана.
 */
+ (UIImage *)classicBarImageHeight:(CGFloat)height strip:(CGFloat)strip rounded:(BOOL)rounded {
    CGFloat scale = [UIScreen mainScreen].scale;
    CGFloat hairline = 1.0 / scale;
    CGFloat radius = rounded ? 4.0 : 0.0;
    CGFloat width = radius * 2.0 + 3.0;

    NSArray *stops = [NSArray arrayWithObjects:VKColor(0xC1D1E4), VKColor(0x81A1CC),
                      VKColor(0x3E6CAA), VKColor(0x245493), nil];

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(width, height), YES, scale);
    CGContextRef context = UIGraphicsGetCurrentContext();

    // Под скруглёнными углами — чёрное, цвет строки состояния.
    CGContextSetFillColorWithColor(context, [UIColor blackColor].CGColor);
    CGContextFillRect(context, CGRectMake(0, 0, width, height));

    CGRect bar = CGRectMake(0, strip, width, height - strip);
    UIBezierPath *shape = rounded
        ? [UIBezierPath bezierPathWithRoundedRect:bar
                                byRoundingCorners:(UIRectCornerTopLeft | UIRectCornerTopRight)
                                      cornerRadii:CGSizeMake(radius, radius)]
        : [UIBezierPath bezierPathWithRect:bar];

    CGContextSaveGState(context);
    [shape addClip];
    VKFillStops(context, stops, strip, height);

    CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:1.0 alpha:0.55].CGColor);
    CGContextFillRect(context, CGRectMake(0, strip, width, hairline));
    CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:1.0 alpha:0.22].CGColor);
    CGContextFillRect(context, CGRectMake(0, strip + hairline, width, hairline));
    CGContextRestoreGState(context);

    CGContextSetFillColorWithColor(context, VKColor(0x1B3F6E).CGColor);
    CGContextFillRect(context, CGRectMake(0, height - hairline, width, hairline));

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return [self stretchable:image insets:UIEdgeInsetsMake(strip + radius + 1.0, radius + 1.0,
                                                           2.0, radius + 1.0)];
}

+ (UIImage *)classicBarShadow {
    CGFloat scale = [UIScreen mainScreen].scale;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1.0, 3.0), NO, scale);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGFloat shades[3] = { 0.28, 0.12, 0.04 };
    for (int i = 0; i < 3; i++) {
        CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:0.0 alpha:shades[i]].CGColor);
        CGContextFillRect(context, CGRectMake(0, i, 1.0, 1.0));
    }

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return image;
}

+ (UIFont *)classicFontOfSize:(CGFloat)size weight:(NSInteger)weight {
    NSString *name = weight >= 2 ? @"HelveticaNeue-Bold"
                   : weight == 1 ? @"HelveticaNeue-Medium" : @"HelveticaNeue";

    UIFont *font = [UIFont fontWithName:name size:size];

    // Средней насыщенности на самых старых системах может не оказаться —
    // тогда жирная: подпись под названием песни должна отличаться от текста.
    if (font == nil && weight == 1) font = [UIFont fontWithName:@"HelveticaNeue-Bold" size:size];
    if (font == nil) font = weight > 0 ? [UIFont boldSystemFontOfSize:size] : [UIFont systemFontOfSize:size];

    return font;
}

+ (UIColor *)feedBackground {
    return [self skeuomorphic] ? VKColor(0xF9F9FA) : [self pageBackground];
}

/// Светлый градиент макета: #F1F5FB сверху, #8F9295 на трети силы снизу —
/// на фоне страницы это #D9DADD.
static NSArray *VKPanelStops(void) {
    return [NSArray arrayWithObjects:VKColor(0xF1F5FB), VKColor(0xD9DADD), nil];
}

+ (CGFloat)classicPanelShadow {
    return 2.0;
}

+ (UIImage *)classicPanel {
    static UIImage *image = nil;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        CGFloat scale = [UIScreen mainScreen].scale;
        CGFloat hairline = 1.0 / scale;
        CGFloat body = 24.0;
        CGFloat shadow = [self classicPanelShadow];

        UIGraphicsBeginImageContextWithOptions(CGSizeMake(1.0, body + shadow), NO, scale);
        CGContextRef context = UIGraphicsGetCurrentContext();

        VKFillStops(context, VKPanelStops(), 0.0, body);

        // Внутренняя тень сверху (чёрная, 30 %) — панель будто утоплена
        // под край того, что над ней.
        CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:0.0 alpha:0.3].CGColor);
        CGContextFillRect(context, CGRectMake(0, 0, 1.0, hairline));

        // Тень снизу, за краем панели: 30 % и размытие в точку.
        CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:0.0 alpha:0.22].CGColor);
        CGContextFillRect(context, CGRectMake(0, body, 1.0, 1.0));
        CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:0.0 alpha:0.07].CGColor);
        CGContextFillRect(context, CGRectMake(0, body + 1.0, 1.0, 1.0));

        UIImage *drawn = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();

        image = [self stretchable:drawn insets:UIEdgeInsetsMake(2.0, 0, shadow + 1.0, 0)];
    });

    return image;
}

/// Выпуклая плашка: тень под ней, градиент, белая линия под верхним краем.
static void VKDrawRaised(CGContextRef context, UIBezierPath *path, NSArray *stops,
                        CGFloat top, CGFloat bottom, CGFloat shadow) {
    CGFloat hairline = 1.0 / [UIScreen mainScreen].scale;

    CGContextSaveGState(context);
    CGContextSetShadowWithColor(context, CGSizeMake(0, 1.0), 1.0,
                                [UIColor colorWithWhite:0.0 alpha:shadow].CGColor);
    [[stops lastObject] setFill];
    [path fill];
    CGContextRestoreGState(context);

    CGContextSaveGState(context);
    [path addClip];
    VKFillStops(context, stops, top, bottom);

    CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:1.0 alpha:0.5].CGColor);
    CGContextFillRect(context, CGRectMake(0, top + hairline, 4096.0, hairline));
    CGContextRestoreGState(context);

    [[UIColor colorWithWhite:0.0 alpha:0.12] setStroke];
    path.lineWidth = hairline;
    [path stroke];
}

/**
 * Кнопка под записью — небольшая плашка, как в клиенте ВКонтакте для
 * iOS 6: 22 точки высотой, светло-серый градиент и серая рамка. В макете
 * плашки были в 30 точек с тенью, и на телефоне они вышли огромными
 * рядом с текстом записи.
 */
+ (UIImage *)classicButtonActive:(BOOL)active pressed:(BOOL)pressed {
    CGFloat radius = 4.0, height = 22.0;
    CGFloat width = radius * 2.0 + 4.0;
    CGFloat hairline = 1.0 / [UIScreen mainScreen].scale;

    NSArray *stops = active
        ? [NSArray arrayWithObjects:VKColor(0x96B9E9), VKColor(0x446FA8), VKColor(0x415268), nil]
        : [NSArray arrayWithObjects:VKColor(0xFBFCFD), VKColor(0xE2E5E9), nil];
    if (pressed) stops = VKShiftStops(stops, -0.08);

    UIColor *border = active ? VKColor(0x34507A) : VKColor(0xB9BFC7);

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(width, height), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGRect rect = CGRectMake(0.5, 0.5, width - 1.0, height - 1.5);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius];

    // Белая линия под нижним краем — плашка чуть приподнята над страницей.
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, 0, 1.0);
    [[UIColor colorWithWhite:1.0 alpha:0.9] setStroke];
    path.lineWidth = hairline;
    [path stroke];
    CGContextRestoreGState(context);

    CGContextSaveGState(context);
    [path addClip];
    VKFillStops(context, stops, CGRectGetMinY(rect), CGRectGetMaxY(rect));
    CGContextRestoreGState(context);

    [border setStroke];
    path.lineWidth = 1.0;
    [path stroke];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return [self stretchable:image insets:UIEdgeInsetsMake(radius + 1.0, radius + 1.0,
                                                           radius + 2.0, radius + 1.0)];
}

/**
 * Кнопка плеера — выпуклая, в лунке: вокруг неё кольцо с обратным
 * градиентом, как у кнопок iPod в iOS 6. Круглая или квадратная.
 */
+ (UIImage *)classicWellButtonSide:(CGFloat)side round:(BOOL)round pressed:(BOOL)pressed {
    CGFloat ring = round ? 3.0 : 2.0;

    NSArray *stops = VKPanelStops();
    if (pressed) stops = VKShiftStops(stops, -0.08);

    NSArray *well = [NSArray arrayWithObjects:VKColor(0xC3C6CB), VKColor(0xF4F5F7), nil];

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGRect outer = CGRectInset(CGRectMake(0, 0, side, side), 0.5, 0.5);
    CGRect inner = CGRectInset(outer, ring, ring);
    inner.size.height -= 1.0;

    UIBezierPath *outerPath = round ? [UIBezierPath bezierPathWithOvalInRect:outer]
                                    : [UIBezierPath bezierPathWithRoundedRect:outer cornerRadius:6.0];
    UIBezierPath *innerPath = round ? [UIBezierPath bezierPathWithOvalInRect:inner]
                                    : [UIBezierPath bezierPathWithRoundedRect:inner cornerRadius:5.0];

    CGContextSaveGState(context);
    [outerPath addClip];
    VKFillStops(context, well, CGRectGetMinY(outer), CGRectGetMaxY(outer));
    CGContextRestoreGState(context);

    [[UIColor colorWithWhite:0.0 alpha:0.14] setStroke];
    outerPath.lineWidth = 1.0 / [UIScreen mainScreen].scale;
    [outerPath stroke];

    VKDrawRaised(context, innerPath, stops, CGRectGetMinY(inner), CGRectGetMaxY(inner), 0.5);

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return image;
}

+ (UIImage *)classicRoundButtonSide:(CGFloat)side pressed:(BOOL)pressed {
    return [self classicWellButtonSide:side round:YES pressed:pressed];
}

+ (UIImage *)classicSquareButtonSide:(CGFloat)side pressed:(BOOL)pressed {
    return [self classicWellButtonSide:side round:NO pressed:pressed];
}

/**
 * Дорожка ползунка: пройденная часть — синий градиент с тёмной рамкой
 * (из макета: #A8C2E7 → #1C4EAA, рамка #1E386B → #6180B7), оставшаяся —
 * светлая, вдавленная.
 */
+ (UIImage *)classicTrackFilled:(BOOL)filled {
    CGFloat height = 10.0, radius = 4.0;
    CGFloat width = radius * 2.0 + 3.0;

    NSArray *stops = filled
        ? [NSArray arrayWithObjects:VKColor(0xA8C2E7), VKColor(0x1C4EAA), nil]
        : [NSArray arrayWithObjects:VKColor(0xC9CCD1), VKColor(0xFDFDFE), nil];
    UIColor *border = filled ? VKColor(0x2E4E88) : VKColor(0x9A9EA5);

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(width, height), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGRect rect = CGRectMake(0.5, 1.0, width - 1.0, 8.0);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius];

    CGContextSaveGState(context);
    [path addClip];
    VKFillStops(context, stops, CGRectGetMinY(rect), CGRectGetMaxY(rect));
    CGContextRestoreGState(context);

    [border setStroke];
    path.lineWidth = 1.0 / [UIScreen mainScreen].scale;
    [path stroke];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return [self stretchable:image insets:UIEdgeInsetsMake(0, radius + 1.0, 0, radius + 1.0)];
}

+ (UIImage *)classicThumb {
    CGFloat side = 22.0;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGRect rect = CGRectMake(2.0, 1.5, side - 4.0, side - 4.0);
    NSArray *stops = [NSArray arrayWithObjects:VKColor(0xFBFCFD), VKColor(0xC4C7CB), nil];

    VKDrawRaised(context, [UIBezierPath bezierPathWithOvalInRect:rect], stops,
                 CGRectGetMinY(rect), CGRectGetMaxY(rect), 0.5);

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return image;
}

/**
 * Общее оформление кнопок полосы.
 *
 * Трогается только там, где нужно своё: объёмный вид на iOS 7+. В остальных
 * случаях ставится nil — «как у системы», — и это же снимает наше при
 * выключении. Спрашивать надо класс (instancesRespondToSelector:), а не
 * прокси: тот подставной и отвечает «нет» почти на всё (MAXTheme.m).
 */
+ (void)applyAppearance {
    if (![UIBarButtonItem instancesRespondToSelector:
              @selector(setBackgroundImage:forState:barMetrics:)]) return;

    BOOL classic = [self skeuomorphic];
    BOOL own = [self drawsOwnChrome];
    id proxy = [UIBarButtonItem appearance];

    // Кнопки — по макету на всех системах: системные iOS 5–6, покрашенные
    // tintColor, выходили другого оттенка, чем полоса под ними.
    UIImage *normal = classic ? [self barCapsuleBack:NO pressed:NO] : nil;
    UIImage *pressed = classic ? [self barCapsuleBack:NO pressed:YES] : nil;

    [proxy setBackgroundImage:normal forState:UIControlStateNormal
                   barMetrics:UIBarMetricsDefault];
    [proxy setBackgroundImage:pressed forState:UIControlStateHighlighted
                   barMetrics:UIBarMetricsDefault];

    // Системная «назад» на iOS 7+ не перекрашивается: там она не берёт
    // ни шрифта, ни отступов, и подпись уезжала за край подложки.
    // Вместо неё ставится своя (installBackButtonOn:…). На iOS 5–6
    // системная подложку принимает как надо — ей и отдаётся капсула с носом.
    BOOL legacyBack = classic && [self legacySystem];

    [proxy setBackButtonBackgroundImage:(legacyBack ? [self barCapsuleBack:YES pressed:NO] : nil)
                               forState:UIControlStateNormal
                             barMetrics:UIBarMetricsDefault];
    [proxy setBackButtonBackgroundImage:(legacyBack ? [self barCapsuleBack:YES pressed:YES] : nil)
                               forState:UIControlStateHighlighted
                             barMetrics:UIBarMetricsDefault];
    [proxy setBackButtonTitlePositionAdjustment:UIOffsetZero
                                  forBarMetrics:UIBarMetricsDefault];

    NSDictionary *title = own
        ? [self barTextAttributesWithColor:[UIColor whiteColor]
                                      font:[UIFont boldSystemFontOfSize:12.0]
                                  embossed:YES]
        : nil;

    [proxy setTitleTextAttributes:title forState:UIControlStateNormal];
    [proxy setTitleTextAttributes:title forState:UIControlStateHighlighted];
}

/// Поле iOS 6 — пять точек; с iOS 7 система ставит шестнадцать.
static const CGFloat VKLegacyBarMargin = 5.0;
static const CGFloat VKModernBarMargin = 16.0;

+ (void)setLeftItem:(UIBarButtonItem *)item forItem:(UINavigationItem *)navigationItem {
    if (item == nil) {
        navigationItem.leftBarButtonItems = nil;
        return;
    }

    if (![self drawsOwnChrome] || item.customView == nil) {
        navigationItem.leftBarButtonItem = item;
        return;
    }

    UIBarButtonItem *spacer = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace target:nil action:nil];
    spacer.width = -(VKModernBarMargin - VKLegacyBarMargin);

    navigationItem.leftBarButtonItems = [NSArray arrayWithObjects:spacer, item, nil];
}

+ (CGFloat)barEdgeMargin {
    return [self legacySystem] ? VKLegacyBarMargin : VKModernBarMargin;
}

+ (void)installBackButtonOn:(UIViewController *)controller
                   previous:(UIViewController *)previous
                     target:(id)target
                     action:(SEL)action {
    if (![self drawsOwnChrome]) return;
    if (controller.navigationItem.leftBarButtonItem != nil) return;

    UIFont *font = [UIFont boldSystemFontOfSize:12.0];

    NSString *title = previous.navigationItem.title;
    if (title.length == 0) title = previous.title;

    // Длинное имя iOS 6 заменяла на «Назад» — кнопка не должна отнимать
    // место у заголовка.
    if (title.length == 0 || [title sizeWithFont:font].width > 86.0) title = @"Назад";

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

    [button setBackgroundImage:[self barCapsuleBack:YES pressed:NO]
                      forState:UIControlStateNormal];
    [button setBackgroundImage:[self barCapsuleBack:YES pressed:YES]
                      forState:UIControlStateHighlighted];

    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = font;
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button setTitleShadowColor:[UIColor colorWithWhite:0.0 alpha:0.35]
                       forState:UIControlStateNormal];
    button.titleLabel.shadowOffset = CGSizeMake(0, -1.0);

    // Ширина — по подписи: нос слева занимает десять точек, и подпись
    // отступает от него, справа — от скругления.
    UIEdgeInsets padding = UIEdgeInsetsMake(0, 14.0, 0, 8.0);
    button.contentEdgeInsets = padding;

    CGFloat width = ceilf([title sizeWithFont:font].width) + padding.left + padding.right;
    button.frame = CGRectMake(0, 0, width, 30.0);

    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];

    [self setLeftItem:[[UIBarButtonItem alloc] initWithCustomView:button]
              forItem:controller.navigationItem];
}

+ (UIImage *)embossedIconNamed:(NSString *)name size:(CGFloat)size color:(UIColor *)color {
    UIImage *flat = [VKIcons iconNamed:name size:size color:color];
    if (![self skeuomorphic] || flat == nil) return flat;

    UIImage *shadow = [VKIcons iconNamed:name size:size
                                   color:[UIColor colorWithWhite:0.0 alpha:0.45]];

    // Тень — та же фигура на точку выше: свет в iOS 6 падал сверху,
    // и светлое на тёмном выглядело вдавленным.
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size + 1.0), NO, 0.0);
    [shadow drawAtPoint:CGPointMake(0, 0)];
    [flat drawAtPoint:CGPointMake(0, 1.0)];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return image;
}

+ (UIBarButtonItem *)barButtonWithIcon:(NSString *)name target:(id)target action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

    if ([self skeuomorphic]) {
        // Капсула — та же, что у прочих кнопок полосы (applyAppearance),
        // размером из макета: 31 на 29 точек, почти квадрат.
        button.frame = CGRectMake(0, 0, 33, 30);

        [button setBackgroundImage:[self barCapsuleBack:NO pressed:NO]
                          forState:UIControlStateNormal];
        [button setBackgroundImage:[self barCapsuleBack:NO pressed:YES]
                          forState:UIControlStateHighlighted];
        [button setImage:[self embossedIconNamed:name size:18.0 color:[UIColor whiteColor]]
                forState:UIControlStateNormal];
    } else {
        button.frame = CGRectMake(0, 0, 34, 30);
        [button setImage:[VKIcons iconNamed:name size:22.0 color:[UIColor whiteColor]]
                forState:UIControlStateNormal];
    }

    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];

    return [[UIBarButtonItem alloc] initWithCustomView:button];
}

+ (void)embossLabel:(UILabel *)label onDark:(BOOL)dark {
    if (![self skeuomorphic]) {
        label.shadowColor = nil;
        return;
    }

    // На тёмном тень тёмная и сверху, на светлом — белая и снизу:
    // и то и другое читается как «буквы вдавлены в поверхность».
    label.shadowColor = dark ? [UIColor colorWithWhite:0.0 alpha:0.45]
                             : [UIColor colorWithWhite:1.0 alpha:0.85];
    label.shadowOffset = CGSizeMake(0, dark ? -1.0 : 1.0);
}

#pragma mark - Строка ввода в духе iOS 6

+ (UIImage *)composerBackground {
    if (![self skeuomorphic]) return nil;

    return [self gradientFrom:VKColor(0xF0F1F3)
                           to:VKColor(0xD3D8DE)
                       height:44.0
                         edge:VKColor(0x9CA3AC)
                     atBottom:NO];
}

+ (UIButton *)composerSendButton {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

    [button setTitle:@"Отправить" forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:14.0];

    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button setTitleShadowColor:[UIColor colorWithWhite:0.0 alpha:0.4]
                       forState:UIControlStateNormal];
    button.titleLabel.shadowOffset = CGSizeMake(0, -1.0);

    [button setBackgroundImage:[self capsuleWithColor:[self blue] radius:14.0
                                               height:30.0 pressed:NO]
                      forState:UIControlStateNormal];
    [button setBackgroundImage:[self capsuleWithColor:[self blue] radius:14.0
                                               height:30.0 pressed:YES]
                      forState:UIControlStateHighlighted];

    return button;
}

#pragma mark - Меню в духе iOS 6

+ (UIColor *)menuBackground { return VKColor(0x2E3843); }
+ (UIColor *)menuText       { return [UIColor colorWithWhite:0.90 alpha:1.0]; }

/**
 * Строка меню: ровный цвет и две волосяные линии — светлая сверху,
 * тёмная снизу. Вместе они и дают тот самый «вырезанный» разделитель:
 * одна линия читалась бы просто полоской.
 *
 * Градиент — только у выбранной, ярко-синий, как у меню ВКонтакте
 * для iOS 6. Градиент на каждой строке превращал меню в стопку
 * одинаковых плашек.
 */
+ (UIImage *)menuRowSelected:(BOOL)selected height:(CGFloat)height {
    CGFloat scale = [UIScreen mainScreen].scale;
    CGFloat hairline = 1.0 / scale;

    UIColor *base = [self menuBackground];

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1.0, height), YES, scale);
    CGContextRef context = UIGraphicsGetCurrentContext();

    if (selected) {
        VKFillGradient(context, VKColor(0x3A8CF2), VKColor(0x135FD9), 0.0, height);

        CGContextSetFillColorWithColor(context, VKColor(0x6AAAF7).CGColor);
        CGContextFillRect(context, CGRectMake(0, 0, 1.0, hairline));

        CGContextSetFillColorWithColor(context, VKColor(0x0B4BB5).CGColor);
        CGContextFillRect(context, CGRectMake(0, height - hairline, 1.0, hairline));
    } else {
        CGContextSetFillColorWithColor(context, base.CGColor);
        CGContextFillRect(context, CGRectMake(0, 0, 1.0, height));

        CGContextSetFillColorWithColor(context, [self color:base shiftedBy:0.05].CGColor);
        CGContextFillRect(context, CGRectMake(0, 0, 1.0, hairline));

        CGContextSetFillColorWithColor(context, [self color:base shiftedBy:-0.08].CGColor);
        CGContextFillRect(context, CGRectMake(0, height - hairline, 1.0, hairline));
    }

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return [self stretchable:image insets:UIEdgeInsetsMake(2.0, 0, 2.0, 0)];
}

+ (UIImage *)badgeCapsule {
    return [self badgeCapsuleWithColor:VKColor(0x5B7FA6)];
}

+ (UIImage *)badgeCapsuleWithColor:(UIColor *)color {
    return [self capsuleWithColor:color radius:9.0 height:20.0 pressed:NO];
}

/// Метка нашей подложки строки: по ней видно, что ячейка уже оформлена
/// и собирать подложку заново при каждом появлении незачем.
static const NSInteger VKRowStyleTag = 0x56524F57;

+ (void)applyListRowStyleTo:(UITableViewCell *)cell {
    if (![self skeuomorphic] || cell == nil) return;

    if (cell.backgroundView.tag != VKRowStyleTag) {
        UIImageView *row = [[UIImageView alloc] initWithImage:
                            [self listRowHighlighted:NO height:44.0]];
        row.tag = VKRowStyleTag;
        cell.backgroundView = row;

        // Нажатие — тот самый синий градиент iOS 6.
        cell.selectedBackgroundView = [[UIImageView alloc] initWithImage:
            [self gradientFrom:VKColor(0x058CF5) to:VKColor(0x015FE6)
                        height:44.0 edge:nil atBottom:YES]];
    }

    cell.backgroundColor = [UIColor clearColor];
    cell.contentView.backgroundColor = [UIColor clearColor];

    [self clearLabelsIn:cell.contentView depth:0];
}

/**
 * Подписи — прозрачными и белыми при нажатии.
 *
 * Трогаются только залитые белым: подписи с тёмной плашкой (длительность
 * поверх кадра видео) остаются как есть, иначе плашка пропала бы.
 */
+ (void)clearLabelsIn:(UIView *)view depth:(NSInteger)depth {
    for (UIView *child in view.subviews) {
        if ([child isKindOfClass:[UILabel class]]) {
            UILabel *label = (UILabel *)child;

            CGFloat r = 0, g = 0, b = 0, a = 0;
            UIColor *fill = label.backgroundColor;

            if (fill != nil && ![fill getRed:&r green:&g blue:&b alpha:&a]) {
                CGFloat white = 0;
                if ([fill getWhite:&white alpha:&a]) r = g = b = white;
            }

            if (fill != nil && a > 0.99 && r > 0.94 && g > 0.94 && b > 0.94) {
                label.backgroundColor = [UIColor clearColor];
            }

            label.highlightedTextColor = [UIColor whiteColor];
        } else if (depth < 2 && ![child isKindOfClass:[UIImageView class]]) {
            [self clearLabelsIn:child depth:depth + 1];
        }
    }
}

+ (UIImage *)listRowHighlighted:(BOOL)highlighted height:(CGFloat)height {
    CGFloat scale = [UIScreen mainScreen].scale;
    CGFloat hairline = 1.0 / scale;

    UIColor *top = highlighted ? VKColor(0xEEF3F9) : [UIColor whiteColor];
    UIColor *bottom = highlighted ? VKColor(0xE0E8F2) : VKColor(0xF1F3F5);

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1.0, height), YES, scale);
    CGContextRef context = UIGraphicsGetCurrentContext();

    VKFillGradient(context, top, bottom, 0.0, height);

    CGContextSetFillColorWithColor(context, [UIColor whiteColor].CGColor);
    CGContextFillRect(context, CGRectMake(0, 0, 1.0, hairline));

    CGContextSetFillColorWithColor(context, VKColor(0xC8CDD3).CGColor);
    CGContextFillRect(context, CGRectMake(0, height - hairline, 1.0, hairline));

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return [self stretchable:image insets:UIEdgeInsetsMake(2.0, 0, 2.0, 0)];
}

#pragma mark - Сгруппированные таблицы

/**
 * Полоски фона сгруппированной таблицы — тот самый серо-голубой «вельвет»
 * iOS 5–6. До iOS 7 его отдаёт сама система (groupTableViewBackgroundColor),
 * с iOS 7 этот цвет стал ровным серым, и полоски рисуются здесь: ширина
 * шага и оттенки сняты с iOS 6.
 */
+ (UIColor *)pinstripeColor {
    static UIColor *color = nil;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(7.0, 1.0), YES, 1.0);
        CGContextRef context = UIGraphicsGetCurrentContext();

        CGContextSetFillColorWithColor(context, VKColor(0xC5CCD4).CGColor);
        CGContextFillRect(context, CGRectMake(0, 0, 7.0, 1.0));
        CGContextSetFillColorWithColor(context, VKColor(0xCBD2D8).CGColor);
        CGContextFillRect(context, CGRectMake(0, 0, 4.0, 1.0));

        UIImage *tile = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();

        color = [UIColor colorWithPatternImage:tile];
    });

    return color;
}

+ (void)applyToGroupedTable:(UITableView *)table {
    if (![self drawsOwnChrome]) return;

    table.backgroundView = nil;
    table.backgroundColor = [self pinstripeColor];

    // Разделители нарисованы в самих блоках: системный шёл бы поперёк
    // блока и за его края.
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
}

/**
 * Блок сгруппированной таблицы — скругляются только углы, смотрящие
 * наружу секции (MAXTheme.m, groupedBlockImageTop:bottom:pressed:).
 */
+ (UIImage *)groupedBlockTop:(BOOL)top bottom:(BOOL)bottom pressed:(BOOL)pressed {
    CGFloat radius = 8.0;
    CGFloat topCap = top ? radius + 1.0 : 2.0;
    CGFloat bottomCap = bottom ? radius + 1.0 : 2.0;
    CGFloat width = radius * 2.0 + 2.0;
    CGFloat height = topCap + 1.0 + bottomCap;
    CGFloat hairline = 1.0 / [UIScreen mainScreen].scale;

    UIColor *fill = pressed ? [self blue] : [UIColor whiteColor];
    UIColor *border = [UIColor colorWithWhite:0.67 alpha:1.0];

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(width, height), NO,
                                           [UIScreen mainScreen].scale);

    UIRectCorner corners = 0;
    if (top) corners |= UIRectCornerTopLeft | UIRectCornerTopRight;
    if (bottom) corners |= UIRectCornerBottomLeft | UIRectCornerBottomRight;

    CGFloat y = top ? 0.5 : -radius;
    CGRect rect = CGRectMake(0.5, y, width - 1.0, height - y - (bottom ? 1.5 : -radius));

    UIBezierPath *path = corners
        ? [UIBezierPath bezierPathWithRoundedRect:rect byRoundingCorners:corners
                                      cornerRadii:CGSizeMake(radius, radius)]
        : [UIBezierPath bezierPathWithRect:rect];

    // Белый отблеск под нижним краем — блок будто лежит на ткани.
    if (bottom) {
        UIBezierPath *glow = [UIBezierPath bezierPathWithRoundedRect:CGRectOffset(rect, 0, 1.0)
                                                   byRoundingCorners:corners
                                                         cornerRadii:CGSizeMake(radius, radius)];
        [[UIColor colorWithWhite:1.0 alpha:0.7] setStroke];
        glow.lineWidth = 1.0;
        [glow stroke];
    }

    [fill setFill];
    [path fill];

    [border setStroke];
    path.lineWidth = 1.0;
    [path stroke];

    if (!bottom) {
        [[UIColor colorWithWhite:0.80 alpha:1.0] setFill];
        UIRectFill(CGRectMake(1.0, height - hairline, width - 2.0, hairline));
    }

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return [self stretchable:image insets:UIEdgeInsetsMake(topCap, radius, bottomCap, radius)];
}

/// Блок вставлен от краёв: подложку ячейки система растягивает во всю
/// ширину, поэтому сам блок лежит внутри неё с полями.
+ (UIView *)groupedBackgroundTop:(BOOL)top bottom:(BOOL)bottom pressed:(BOOL)pressed {
    UIView *wrapper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320.0, 44.0)];
    wrapper.backgroundColor = [UIColor clearColor];

    UIImageView *block = [[UIImageView alloc] initWithImage:
                          [self groupedBlockTop:top bottom:bottom pressed:pressed]];
    block.frame = CGRectInset(wrapper.bounds, 9.0, 0);
    block.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [wrapper addSubview:block];

    return wrapper;
}

+ (void)applyToGroupedCell:(UITableViewCell *)cell
                 indexPath:(NSIndexPath *)indexPath
                     table:(UITableView *)table {
    if (![self drawsOwnChrome]) return;

    NSInteger count = [table numberOfRowsInSection:indexPath.section];
    BOOL top = (indexPath.row == 0);
    BOOL bottom = (indexPath.row == count - 1);

    cell.backgroundColor = [UIColor clearColor];
    cell.backgroundView = [self groupedBackgroundTop:top bottom:bottom pressed:NO];

    if (cell.selectionStyle != UITableViewCellSelectionStyleNone) {
        cell.selectedBackgroundView = [self groupedBackgroundTop:top bottom:bottom pressed:YES];
    }

    // Подписи отодвигает от рамки блока сама ячейка — и слева, и справа
    // (см. VKGroupedCell.h). Отступ строки (indentationLevel) двигал только
    // левую подпись, и та уходила вглубь, а значение справа липло к рамке.
    if ([cell isKindOfClass:[VKGroupedCell class]]) {
        ((VKGroupedCell *)cell).blockInset = 9.0;
    }
}

#pragma mark - Заглушки

/// Силуэт в кружке. Рисуется кодом, а не картинкой: иначе понадобились бы
/// три файла на три плотности экрана.
+ (UIImage *)placeholderWithCommunity:(BOOL)community {
    CGFloat side = 100.0;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGContextSetFillColorWithColor(context, [self placeholderBackground].CGColor);
    CGContextFillEllipseInRect(context, CGRectMake(0, 0, side, side));

    CGContextSetFillColorWithColor(context, [UIColor whiteColor].CGColor);

    if (community) {
        // Два силуэта рядом — так сообщество отличается от человека
        // и в списке диалогов, и в поиске.
        CGContextFillEllipseInRect(context, CGRectMake(side * 0.20, side * 0.26,
                                                       side * 0.22, side * 0.22));
        CGContextFillEllipseInRect(context, CGRectMake(side * 0.54, side * 0.26,
                                                       side * 0.22, side * 0.22));
        CGContextFillEllipseInRect(context, CGRectMake(side * 0.08, side * 0.56,
                                                       side * 0.46, side * 0.40));
        CGContextFillEllipseInRect(context, CGRectMake(side * 0.44, side * 0.56,
                                                       side * 0.46, side * 0.40));
    } else {
        CGContextFillEllipseInRect(context, CGRectMake(side * 0.32, side * 0.20,
                                                       side * 0.36, side * 0.36));
        CGContextFillEllipseInRect(context, CGRectMake(side * 0.16, side * 0.60,
                                                       side * 0.68, side * 0.56));
    }

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return image;
}

/// Готовая картинка из набора, перенесённого из клиента под Windows Phone.
/// Хранится в памяти: заглушек на экране бывает по десятку, и читать файл
/// на каждую ячейку незачем.
+ (UIImage *)artNamed:(NSString *)name {
    static NSMutableDictionary *store = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [[NSMutableDictionary alloc] init]; });

    UIImage *ready = [store objectForKey:name];
    if (ready != nil) return ready;

    NSString *path = [[NSBundle mainBundle] pathForResource:name
                                                     ofType:@"png"
                                                inDirectory:@"art"];
    if (path == nil) return nil;

    UIImage *image = [UIImage imageWithContentsOfFile:path];
    if (image != nil) [store setObject:image forKey:name];

    return image;
}

+ (UIImage *)avatarPlaceholder {
    static UIImage *image = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Сперва заглушка из набора; своя, нарисованная, остаётся на случай,
        // когда набор не собрался в связку.
        image = [self artNamed:@"user_placeholder"];
        if (image == nil) image = [self placeholderWithCommunity:NO];
    });
    return image;
}

+ (UIImage *)communityPlaceholder {
    static UIImage *image = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        image = [self artNamed:@"community_placeholder"];
        if (image == nil) image = [self placeholderWithCommunity:YES];
    });
    return image;
}

/**
 * Заглушка обложки песни — серый квадрат с нотой из того же набора.
 *
 * Рисуется под нужную сторону и запоминается: в списке музыки таких
 * квадратов десятки, и каждый раз собирать картинку заново ни к чему.
 */
+ (UIImage *)trackPlaceholderWithSide:(CGFloat)side {
    static NSMutableDictionary *store = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [[NSMutableDictionary alloc] init]; });

    NSNumber *key = [NSNumber numberWithFloat:(float)side];
    UIImage *ready = [store objectForKey:key];
    if (ready != nil) return ready;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), YES, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGContextSetFillColorWithColor(context, [self playerArtworkBackground].CGColor);
    CGContextFillRect(context, CGRectMake(0, 0, side, side));

    UIImage *note = [VKIcons iconNamed:@"note"
                                  size:side * 0.5
                                 color:[self playerArtworkGlyph]];
    [note drawAtPoint:CGPointMake((side - note.size.width) / 2.0,
                                  (side - note.size.height) / 2.0)];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    if (image != nil) [store setObject:image forKey:key];

    return image;
}

+ (UIImage *)roundImage:(UIImage *)image side:(CGFloat)side {
    if (image == nil || side <= 0) return nil;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGContextAddEllipseInRect(context, CGRectMake(0, 0, side, side));
    CGContextClip(context);

    // Картинка вписывается по короткой стороне и обрезается по длинной:
    // иначе квадратная рамка сплющила бы лица на прямоугольных снимках.
    CGSize size = image.size;
    CGFloat scale = size.width > size.height ? side / size.height : side / size.width;
    CGSize scaled = CGSizeMake(size.width * scale, size.height * scale);

    [image drawInRect:CGRectMake((side - scaled.width) / 2.0,
                                 (side - scaled.height) / 2.0,
                                 scaled.width, scaled.height)];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return result;
}

#pragma mark - Раскладка

/**
 * Отступ сверху для содержимого под полосой заголовка.
 *
 * Считается по месту, а не по версии системы, и это важно. Версия
 * не отвечает на вопрос: на iOS 7 экран начинается под полосой только
 * тогда, когда полоса полупрозрачная. У нас она сплошная
 * (translucent = NO в applyToNavigationBar:), и система сама кладёт
 * содержимое ниже неё — а отступ, посчитанный «по версии», добавлялся
 * к уже готовому и сдвигал всё на лишние 64 точки.
 *
 * Видно это было так: полоса вкладок отъезжала вниз, оставляя белую
 * пустоту под заголовком, а подсказка «Потяните, чтобы обновить»,
 * которой полагается прятаться за верхним краем списка, оказывалась
 * на виду.
 *
 * Поэтому спрашиваем геометрию: где на самом деле кончается полоса
 * заголовка в координатах нашего экрана. Ноль — значит она нас
 * не накрывает.
 */
+ (CGFloat)topInsetForViewController:(UIViewController *)controller {
    UINavigationController *stack = controller.navigationController;
    UINavigationBar *bar = stack.navigationBar;

    if (bar == nil || bar.hidden || controller.view.window == nil) return 0.0;

    CGRect inWindow = [bar convertRect:bar.bounds toView:nil];
    CGRect inView = [controller.view convertRect:inWindow fromView:nil];

    CGFloat bottom = CGRectGetMaxY(inView);
    return bottom > 0.0 ? bottom : 0.0;
}

+ (UIView *)separatorLineWithFrame:(CGRect)frame {
    UIView *line = [[UIView alloc] initWithFrame:frame];
    line.backgroundColor = [self separator];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    return line;
}

@end
