//
//  VKIcons.m
//
//  Значки берутся из набора нашего же клиента под Windows Phone 8.1
//  (папка Resources/icons, перенос — tools/import-icons.py): белые глифы
//  на прозрачном фоне, которые здесь используются как маска и красятся
//  в нужный цвет. Один файл на значок годится и для светлой шторки,
//  и для серой строки под записью.
//
//  Чего в наборе не нашлось, по-прежнему рисуется кодом — в квадрате
//  24×24 с последующим масштабированием. Такой холст выбран не случайно:
//  на нём целыми числами ложатся и половина, и треть, и четверть стороны,
//  поэтому линии не размазываются на границах пикселей.
//

#import "VKIcons.h"

static const CGFloat VKIconCanvas = 24.0;

@implementation VKIcons

#pragma mark - Примитивы

static void VKRect(CGContextRef context, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGContextFillRect(context, CGRectMake(x, y, w, h));
}

static void VKRounded(CGContextRef context, CGFloat x, CGFloat y,
                      CGFloat w, CGFloat h, CGFloat radius) {
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, w, h)
                                                    cornerRadius:radius];
    CGContextAddPath(context, path.CGPath);
    CGContextFillPath(context);
}

static void VKCircle(CGContextRef context, CGFloat cx, CGFloat cy, CGFloat radius) {
    CGContextFillEllipseInRect(context, CGRectMake(cx - radius, cy - radius,
                                                   radius * 2, radius * 2));
}

static void VKRing(CGContextRef context, CGFloat cx, CGFloat cy,
                   CGFloat radius, CGFloat width) {
    CGContextSetLineWidth(context, width);
    CGContextStrokeEllipseInRect(context, CGRectMake(cx - radius, cy - radius,
                                                      radius * 2, radius * 2));
}

static void VKLine(CGContextRef context, CGFloat x1, CGFloat y1,
                   CGFloat x2, CGFloat y2, CGFloat width) {
    CGContextSetLineWidth(context, width);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextMoveToPoint(context, x1, y1);
    CGContextAddLineToPoint(context, x2, y2);
    CGContextStrokePath(context);
}

static void VKPolygon(CGContextRef context, const CGPoint *points, int count) {
    if (count < 3) return;

    CGContextMoveToPoint(context, points[0].x, points[0].y);
    for (int i = 1; i < count; i++) {
        CGContextAddLineToPoint(context, points[i].x, points[i].y);
    }
    CGContextClosePath(context);
    CGContextFillPath(context);
}

#pragma mark - Сами значки

static void VKDrawIcon(NSString *name, CGContextRef context) {
    if ([name isEqualToString:@"menu"]) {
        VKRounded(context, 3, 5, 18, 2.4, 1.2);
        VKRounded(context, 3, 11, 18, 2.4, 1.2);
        VKRounded(context, 3, 17, 18, 2.4, 1.2);

    } else if ([name isEqualToString:@"back"]) {
        VKLine(context, 10, 5, 4, 12, 2.4);
        VKLine(context, 4, 12, 10, 19, 2.4);
        VKLine(context, 4.6, 12, 20, 12, 2.4);

    } else if ([name isEqualToString:@"chevron"]) {
        VKLine(context, 9, 5, 15, 12, 2.0);
        VKLine(context, 15, 12, 9, 19, 2.0);

    } else if ([name isEqualToString:@"down"]) {
        CGPoint points[3] = { {7, 10}, {17, 10}, {12, 16} };
        VKPolygon(context, points, 3);

    } else if ([name isEqualToString:@"search"]) {
        VKRing(context, 10, 10, 6, 2.2);
        VKLine(context, 14.6, 14.6, 20, 20, 2.4);

    } else if ([name isEqualToString:@"more"]) {
        VKCircle(context, 12, 5, 1.9);
        VKCircle(context, 12, 12, 1.9);
        VKCircle(context, 12, 19, 1.9);

    } else if ([name isEqualToString:@"news"]) {
        // Лист с полосками текста.
        VKRounded(context, 3, 4, 18, 16, 2.0);
        CGContextSetBlendMode(context, kCGBlendModeClear);
        VKRect(context, 6, 7, 8, 5);
        VKRect(context, 15.5, 7, 2.5, 1.6);
        VKRect(context, 15.5, 10.4, 2.5, 1.6);
        VKRect(context, 6, 14, 12, 1.6);
        VKRect(context, 6, 17, 9, 1.6);
        CGContextSetBlendMode(context, kCGBlendModeNormal);

    } else if ([name isEqualToString:@"bell"]) {
        UIBezierPath *bell = [UIBezierPath bezierPath];
        [bell moveToPoint:CGPointMake(5, 17)];
        [bell addLineToPoint:CGPointMake(6.5, 15)];
        [bell addLineToPoint:CGPointMake(6.5, 10.5)];
        [bell addCurveToPoint:CGPointMake(12, 4.5)
                controlPoint1:CGPointMake(6.5, 7)
                controlPoint2:CGPointMake(9, 4.5)];
        [bell addCurveToPoint:CGPointMake(17.5, 10.5)
                controlPoint1:CGPointMake(15, 4.5)
                controlPoint2:CGPointMake(17.5, 7)];
        [bell addLineToPoint:CGPointMake(17.5, 15)];
        [bell addLineToPoint:CGPointMake(19, 17)];
        [bell closePath];
        CGContextAddPath(context, bell.CGPath);
        CGContextFillPath(context);
        VKRounded(context, 10.4, 18, 3.2, 3, 1.5);

    } else if ([name isEqualToString:@"envelope"]) {
        VKRounded(context, 2.5, 5, 19, 14, 2.0);
        CGContextSetBlendMode(context, kCGBlendModeClear);
        VKLine(context, 4.5, 7.5, 12, 13, 2.2);
        VKLine(context, 19.5, 7.5, 12, 13, 2.2);
        CGContextSetBlendMode(context, kCGBlendModeNormal);

    } else if ([name isEqualToString:@"person"]) {
        VKCircle(context, 12, 8, 4.2);
        UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:
                              CGRectMake(4.5, 14, 15, 10) cornerRadius:5.0];
        CGContextAddPath(context, body.CGPath);
        CGContextFillPath(context);

    } else if ([name isEqualToString:@"people"]) {
        VKCircle(context, 8, 8.5, 3.6);
        VKCircle(context, 17, 9.5, 2.8);
        UIBezierPath *first = [UIBezierPath bezierPathWithRoundedRect:
                               CGRectMake(1.5, 14, 13, 9) cornerRadius:4.5];
        CGContextAddPath(context, first.CGPath);
        CGContextFillPath(context);
        UIBezierPath *second = [UIBezierPath bezierPathWithRoundedRect:
                                CGRectMake(13, 15, 10, 8) cornerRadius:4.0];
        CGContextAddPath(context, second.CGPath);
        CGContextFillPath(context);

    } else if ([name isEqualToString:@"camera"]) {
        VKRounded(context, 2, 7, 20, 13, 2.5);
        VKRounded(context, 8, 4.5, 8, 3.5, 1.2);
        CGContextSetBlendMode(context, kCGBlendModeClear);
        VKCircle(context, 12, 13.5, 4.2);
        CGContextSetBlendMode(context, kCGBlendModeNormal);
        VKCircle(context, 12, 13.5, 2.4);

    } else if ([name isEqualToString:@"film"]) {
        VKRounded(context, 3, 4, 18, 16, 2.0);
        CGContextSetBlendMode(context, kCGBlendModeClear);
        for (int i = 0; i < 4; i++) {
            VKRect(context, 5, 6 + i * 4, 2.5, 2.5);
            VKRect(context, 16.5, 6 + i * 4, 2.5, 2.5);
        }
        VKRect(context, 9, 6, 6, 12);
        CGContextSetBlendMode(context, kCGBlendModeNormal);

    } else if ([name isEqualToString:@"note"]) {
        VKRect(context, 10.5, 4, 2.2, 13);
        VKCircle(context, 8.2, 17, 3.4);
        UIBezierPath *flag = [UIBezierPath bezierPath];
        [flag moveToPoint:CGPointMake(12.7, 4)];
        [flag addLineToPoint:CGPointMake(19, 6.5)];
        [flag addLineToPoint:CGPointMake(19, 10)];
        [flag addLineToPoint:CGPointMake(12.7, 7.5)];
        [flag closePath];
        CGContextAddPath(context, flag.CGPath);
        CGContextFillPath(context);

    } else if ([name isEqualToString:@"doc"]) {
        UIBezierPath *sheet = [UIBezierPath bezierPath];
        [sheet moveToPoint:CGPointMake(5, 3)];
        [sheet addLineToPoint:CGPointMake(14, 3)];
        [sheet addLineToPoint:CGPointMake(19, 8)];
        [sheet addLineToPoint:CGPointMake(19, 21)];
        [sheet addLineToPoint:CGPointMake(5, 21)];
        [sheet closePath];
        CGContextAddPath(context, sheet.CGPath);
        CGContextFillPath(context);
        CGContextSetBlendMode(context, kCGBlendModeClear);
        VKRect(context, 7.5, 11, 9, 1.5);
        VKRect(context, 7.5, 14.5, 9, 1.5);
        VKRect(context, 7.5, 18, 6, 1.5);
        CGContextSetBlendMode(context, kCGBlendModeNormal);

    } else if ([name isEqualToString:@"gear"]) {
        // Шестерня: круг и восемь зубцов по кругу.
        for (int i = 0; i < 8; i++) {
            CGFloat angle = (CGFloat)i * (CGFloat)M_PI / 4.0;
            CGContextSaveGState(context);
            CGContextTranslateCTM(context, 12, 12);
            CGContextRotateCTM(context, angle);
            VKRounded(context, -1.8, -11, 3.6, 5, 1.0);
            CGContextRestoreGState(context);
        }
        VKCircle(context, 12, 12, 6.5);
        CGContextSetBlendMode(context, kCGBlendModeClear);
        VKCircle(context, 12, 12, 2.8);
        CGContextSetBlendMode(context, kCGBlendModeNormal);

    } else if ([name isEqualToString:@"exit"]) {
        VKRounded(context, 3, 4, 10, 16, 1.8);
        CGContextSetBlendMode(context, kCGBlendModeClear);
        VKRect(context, 5, 6, 6, 12);
        CGContextSetBlendMode(context, kCGBlendModeNormal);
        VKLine(context, 11, 12, 20, 12, 2.2);
        CGPoint arrow[3] = { {21.5, 12}, {16.5, 8.5}, {16.5, 15.5} };
        VKPolygon(context, arrow, 3);

    } else if ([name isEqualToString:@"attach"]) {
        UIBezierPath *clip = [UIBezierPath bezierPath];
        [clip moveToPoint:CGPointMake(16.5, 7)];
        [clip addLineToPoint:CGPointMake(8.5, 15)];
        [clip addCurveToPoint:CGPointMake(11.5, 18)
                controlPoint1:CGPointMake(7, 16.5)
                controlPoint2:CGPointMake(10, 19.5)];
        [clip addLineToPoint:CGPointMake(19, 10.5)];
        [clip addCurveToPoint:CGPointMake(13, 4.5)
                controlPoint1:CGPointMake(22, 7.5)
                controlPoint2:CGPointMake(16, 1.5)];
        [clip addLineToPoint:CGPointMake(5, 12.5)];
        [clip addCurveToPoint:CGPointMake(11, 21)
                controlPoint1:CGPointMake(1, 16.5)
                controlPoint2:CGPointMake(7, 24)];
        CGContextAddPath(context, clip.CGPath);
        CGContextSetLineWidth(context, 1.8);
        CGContextSetLineCap(context, kCGLineCapRound);
        CGContextStrokePath(context);

    } else if ([name isEqualToString:@"send"]) {
        CGPoint plane[4] = { {3, 4}, {21, 12}, {3, 20}, {7, 12} };
        VKPolygon(context, plane, 4);

    } else if ([name isEqualToString:@"mic"]) {
        VKRounded(context, 9, 3, 6, 12, 3.0);
        CGContextSetLineWidth(context, 1.8);
        CGContextAddArc(context, 12, 12, 6.5, 0, (CGFloat)M_PI, 0);
        CGContextStrokePath(context);
        VKRect(context, 11.2, 18, 1.8, 3);

    } else if ([name isEqualToString:@"smile"]) {
        VKRing(context, 12, 12, 8.5, 1.8);
        VKCircle(context, 9, 10, 1.3);
        VKCircle(context, 15, 10, 1.3);
        CGContextSetLineWidth(context, 1.8);
        CGContextAddArc(context, 12, 12.5, 4.5, 0.3 * (CGFloat)M_PI, 0.7 * (CGFloat)M_PI, 0);
        CGContextStrokePath(context);

    } else if ([name isEqualToString:@"comment"]) {
        UIBezierPath *bubble = [UIBezierPath bezierPathWithRoundedRect:
                                CGRectMake(2.5, 4, 19, 14) cornerRadius:3.0];
        CGContextAddPath(context, bubble.CGPath);
        CGContextFillPath(context);
        CGPoint tail[3] = { {6, 17}, {6, 22}, {11, 17} };
        VKPolygon(context, tail, 3);

    } else if ([name isEqualToString:@"repost"]) {
        // Рупор: конус и ручка.
        CGPoint horn[4] = { {4, 9}, {12, 5}, {12, 19}, {4, 15} };
        VKPolygon(context, horn, 4);
        VKRounded(context, 12, 8, 8, 8, 2.0);
        VKRect(context, 5.5, 15, 3, 6);

    } else if ([name isEqualToString:@"like"]) {
        UIBezierPath *heart = [UIBezierPath bezierPath];
        [heart moveToPoint:CGPointMake(12, 20.5)];
        [heart addCurveToPoint:CGPointMake(2.5, 9.5)
                 controlPoint1:CGPointMake(6, 16)
                 controlPoint2:CGPointMake(2.5, 13)];
        [heart addCurveToPoint:CGPointMake(12, 7.5)
                 controlPoint1:CGPointMake(2.5, 4.5)
                 controlPoint2:CGPointMake(9.5, 3.5)];
        [heart addCurveToPoint:CGPointMake(21.5, 9.5)
                 controlPoint1:CGPointMake(14.5, 3.5)
                 controlPoint2:CGPointMake(21.5, 4.5)];
        [heart addCurveToPoint:CGPointMake(12, 20.5)
                 controlPoint1:CGPointMake(21.5, 13)
                 controlPoint2:CGPointMake(18, 16)];
        [heart closePath];
        CGContextAddPath(context, heart.CGPath);
        CGContextFillPath(context);

    } else if ([name isEqualToString:@"eye"]) {
        UIBezierPath *eye = [UIBezierPath bezierPath];
        [eye moveToPoint:CGPointMake(2, 12)];
        [eye addQuadCurveToPoint:CGPointMake(22, 12) controlPoint:CGPointMake(12, 3)];
        [eye addQuadCurveToPoint:CGPointMake(2, 12) controlPoint:CGPointMake(12, 21)];
        [eye closePath];
        CGContextAddPath(context, eye.CGPath);
        CGContextFillPath(context);
        CGContextSetBlendMode(context, kCGBlendModeClear);
        VKCircle(context, 12, 12, 3.2);
        CGContextSetBlendMode(context, kCGBlendModeNormal);
        VKCircle(context, 12, 12, 1.8);

    } else if ([name isEqualToString:@"play"]) {
        CGPoint triangle[3] = { {8, 5}, {19, 12}, {8, 19} };
        VKPolygon(context, triangle, 3);

    } else if ([name isEqualToString:@"pause"]) {
        VKRounded(context, 7, 5, 3.6, 14, 1.0);
        VKRounded(context, 13.4, 5, 3.6, 14, 1.0);

    } else if ([name isEqualToString:@"download"]) {
        // Стрелка вниз над поддоном. Одним и тем же значком помечены
        // и кнопка «скачать», и уже скачанное в списке: это одно
        // и то же действие в двух состояниях, и разводить их
        // в разные образы значило бы учить человека двум значкам
        // вместо одного.
        VKLine(context, 12, 3.5, 12, 14.5, 2.0);
        VKLine(context, 7.5, 10, 12, 14.5, 2.0);
        VKLine(context, 16.5, 10, 12, 14.5, 2.0);

        VKLine(context, 5, 19.5, 19, 19.5, 2.0);

    } else if ([name isEqualToString:@"expand"]) {
        // Полный экран: четыре уголка, растянутые от середины к краям.
        // Именно уголки, а не стрелки, — так этот значок рисуют и в самом
        // ВКонтакте, и в системном проигрывателе.
        VKLine(context, 3, 8, 3, 3, 2.0);
        VKLine(context, 3, 3, 8, 3, 2.0);

        VKLine(context, 16, 3, 21, 3, 2.0);
        VKLine(context, 21, 3, 21, 8, 2.0);

        VKLine(context, 21, 16, 21, 21, 2.0);
        VKLine(context, 21, 21, 16, 21, 2.0);

        VKLine(context, 8, 21, 3, 21, 2.0);
        VKLine(context, 3, 21, 3, 16, 2.0);

    } else if ([name isEqualToString:@"plus"]) {
        VKRounded(context, 10.8, 4, 2.4, 16, 1.2);
        VKRounded(context, 4, 10.8, 16, 2.4, 1.2);

    } else if ([name isEqualToString:@"check"]) {
        VKLine(context, 4, 12.5, 9.5, 18, 2.4);
        VKLine(context, 9.5, 18, 20, 6, 2.4);

    } else if ([name isEqualToString:@"refresh"]) {
        CGContextSetLineWidth(context, 2.2);
        CGContextAddArc(context, 12, 12, 7.5, -0.2 * (CGFloat)M_PI, 1.15 * (CGFloat)M_PI, 0);
        CGContextStrokePath(context);
        CGPoint arrow[3] = { {18, 3.5}, {20.5, 10}, {13.5, 8.5} };
        VKPolygon(context, arrow, 3);

    } else if ([name isEqualToString:@"android"]) {
        // Значок у друзей в сети — по нему видно, откуда человек пишет.
        CGContextSetLineWidth(context, 1.4);
        VKLine(context, 7, 5, 8.5, 7.5, 1.4);
        VKLine(context, 17, 5, 15.5, 7.5, 1.4);
        UIBezierPath *head = [UIBezierPath bezierPath];
        [head addArcWithCenter:CGPointMake(12, 12) radius:5.5
                    startAngle:(CGFloat)M_PI endAngle:0 clockwise:YES];
        [head closePath];
        CGContextAddPath(context, head.CGPath);
        CGContextFillPath(context);
        VKRounded(context, 6.5, 12.5, 11, 6, 1.5);
        VKRounded(context, 3, 11, 2.6, 7, 1.3);
        VKRounded(context, 18.4, 11, 2.6, 7, 1.3);

    } else if ([name isEqualToString:@"apple"]) {
        VKCircle(context, 9.5, 13, 4.6);
        VKCircle(context, 14.5, 13, 4.6);
        VKRect(context, 9.5, 8.6, 5, 8);
        CGPoint leaf[3] = { {12.6, 7.5}, {15.5, 3.5}, {12.6, 4.5} };
        VKPolygon(context, leaf, 3);
        CGContextSetBlendMode(context, kCGBlendModeClear);
        VKCircle(context, 16.5, 5.5, 3.0);
        CGContextSetBlendMode(context, kCGBlendModeNormal);

    } else if ([name isEqualToString:@"dot"]) {
        VKCircle(context, 12, 12, 4.5);

    // Значки плеера из макета Figma (VKTheme, «Макет Figma»). В макете это
    // набор Bootstrap Icons; здесь они перерисованы по форме, а не
    // перенесены: своих картинок в наборе под эти имена нет, и не нужно.
    } else if ([name isEqualToString:@"classic_share"]) {
        CGPoint head[3] = { {2.5, 11}, {10, 4}, {10, 18} };
        VKPolygon(context, head, 3);
        UIBezierPath *tail = [UIBezierPath bezierPath];
        [tail moveToPoint:CGPointMake(9.5, 8)];
        [tail addCurveToPoint:CGPointMake(21.5, 20)
                controlPoint1:CGPointMake(16.5, 8)
                controlPoint2:CGPointMake(21.5, 12.5)];
        [tail addCurveToPoint:CGPointMake(9.5, 14)
                controlPoint1:CGPointMake(18.5, 16)
                controlPoint2:CGPointMake(14.5, 14)];
        [tail closePath];
        CGContextAddPath(context, tail.CGPath);
        CGContextFillPath(context);

    } else if ([name isEqualToString:@"classic_rewind"]) {
        CGPoint first[3] = { {12, 6}, {12, 18}, {3, 12} };
        CGPoint second[3] = { {21, 6}, {21, 18}, {12, 12} };
        VKPolygon(context, first, 3);
        VKPolygon(context, second, 3);

    } else if ([name isEqualToString:@"classic_forward"]) {
        CGPoint first[3] = { {3, 6}, {3, 18}, {12, 12} };
        CGPoint second[3] = { {12, 6}, {12, 18}, {21, 12} };
        VKPolygon(context, first, 3);
        VKPolygon(context, second, 3);

    } else if ([name isEqualToString:@"classic_play"]) {
        CGPoint triangle[3] = { {7, 4}, {20, 12}, {7, 20} };
        VKPolygon(context, triangle, 3);

    } else if ([name isEqualToString:@"classic_pause"]) {
        VKRounded(context, 6, 4, 4.4, 16, 1.2);
        VKRounded(context, 13.6, 4, 4.4, 16, 1.2);

    } else if ([name isEqualToString:@"classic_download"]) {
        // Лоток с опущенной в него стрелкой — box-arrow-in-down.
        CGContextSetLineWidth(context, 1.8);
        CGContextSetLineJoin(context, kCGLineJoinRound);
        CGContextMoveToPoint(context, 8, 9);
        CGContextAddLineToPoint(context, 4, 9);
        CGContextAddLineToPoint(context, 4, 21);
        CGContextAddLineToPoint(context, 20, 21);
        CGContextAddLineToPoint(context, 20, 9);
        CGContextAddLineToPoint(context, 16, 9);
        CGContextStrokePath(context);
        VKLine(context, 12, 2.5, 12, 15, 1.8);
        VKLine(context, 8, 11.5, 12, 15.5, 1.8);
        VKLine(context, 16, 11.5, 12, 15.5, 1.8);
    }
}

#pragma mark - Кэш

+ (NSCache *)cache {
    static NSCache *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 64;
    });
    return cache;
}

/**
 * Значок из набора, покрашенный в нужный цвет.
 *
 * Красится он маской: прозрачность картинки говорит, где рисовать, а цвет
 * заливки — чем. Готового способа («шаблонные» картинки UIKit) до iOS 7
 * нет, да и он не помог бы: на iOS 5 приложение должно уметь то же самое.
 *
 * Возвращает nil, если такого файла в наборе нет, — значит, значок
 * рисуется кодом.
 */
+ (UIImage *)maskNamed:(NSString *)name size:(CGFloat)size color:(UIColor *)color {
    NSString *path = [[NSBundle mainBundle] pathForResource:name
                                                     ofType:@"png"
                                                inDirectory:@"icons"];
    if (path == nil) return nil;

    UIImage *source = [UIImage imageWithContentsOfFile:path];
    if (source == nil) return nil;

    // Глиф вписывается в квадрат целиком, сохраняя пропорции: в наборе
    // попадаются и почти квадратные картинки (45×45), и вытянутые (27×41).
    CGSize whole = source.size;
    CGFloat scale = MIN(size / whole.width, size / whole.height);

    CGRect box = CGRectMake((size - whole.width * scale) / 2.0,
                            (size - whole.height * scale) / 2.0,
                            whole.width * scale, whole.height * scale);

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    // Система рисует картинки в перевёрнутых координатах относительно
    // CGContextDrawImage, поэтому холст переворачивается целиком.
    CGContextTranslateCTM(context, 0, size);
    CGContextScaleCTM(context, 1.0, -1.0);

    CGContextClipToMask(context, box, source.CGImage);
    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextFillRect(context, CGRectMake(0, 0, size, size));

    UIImage *painted = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return painted;
}

+ (UIImage *)iconNamed:(NSString *)name size:(CGFloat)size color:(UIColor *)color {
    if (name.length == 0 || size <= 0) return nil;
    if (color == nil) color = [UIColor blackColor];

    CGFloat red = 0, green = 0, blue = 0, alpha = 1;
    [color getRed:&red green:&green blue:&blue alpha:&alpha];

    NSString *key = [NSString stringWithFormat:@"%@|%.0f|%.2f,%.2f,%.2f,%.2f",
                     name, size, red, green, blue, alpha];

    UIImage *ready = [[self cache] objectForKey:key];
    if (ready != nil) return ready;

    UIImage *fromSet = [self maskNamed:name size:size color:color];
    if (fromSet != nil) {
        [[self cache] setObject:fromSet forKey:key];
        return fromSet;
    }

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGFloat scale = size / VKIconCanvas;
    CGContextScaleCTM(context, scale, scale);

    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextSetStrokeColorWithColor(context, color.CGColor);

    VKDrawIcon(name, context);

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    if (image != nil) [[self cache] setObject:image forKey:key];

    return image;
}

@end
