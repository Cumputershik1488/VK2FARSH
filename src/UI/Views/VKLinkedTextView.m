//
//  VKLinkedTextView.m
//

#import "VKLinkedTextView.h"
#import "VKTheme.h"

#import <CoreText/CoreText.h>

@implementation VKLinkedTextView {
    NSString *_text;
    UIFont *_font;
    UIColor *_color;

    NSArray *_links;                      // VKLinkRange внутри
    NSAttributedString *_attributed;
}

#pragma mark - Ссылки в тексте

/// Диапазон ссылки: где она в строке и куда ведёт.
+ (NSArray *)linksIn:(NSString *)text {
    if (text.length == 0) return nil;

    static NSDataDetector *detector = nil;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        detector = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:NULL];
    });

    if (detector == nil) return nil;

    NSMutableArray *found = [NSMutableArray array];

    [detector enumerateMatchesInString:text
                               options:0
                                 range:NSMakeRange(0, text.length)
                            usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        NSString *address = [match.URL absoluteString];
        if (address.length == 0) return;

        [found addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                          [NSValue valueWithRange:match.range], @"range",
                          address, @"url", nil]];
    }];

    return found;
}

#pragma mark - Сборка размеченного текста

+ (NSAttributedString *)attributedText:(NSString *)text
                                  font:(UIFont *)font
                                 color:(UIColor *)color
                                 links:(NSArray *)links {
    if (text.length == 0) return nil;

    CTFontRef ctFont = CTFontCreateWithName((__bridge CFStringRef)font.fontName,
                                            font.pointSize, NULL);

    NSMutableAttributedString *result =
        [[NSMutableAttributedString alloc] initWithString:text];

    NSRange whole = NSMakeRange(0, text.length);

    [result addAttribute:(NSString *)kCTFontAttributeName
                   value:(__bridge id)ctFont
                   range:whole];
    [result addAttribute:(NSString *)kCTForegroundColorAttributeName
                   value:(__bridge id)color.CGColor
                   range:whole];

    // Перенос по словам и одинаковая высота строк: у CoreText по умолчанию
    // высота берётся из шрифта каждой строки, и абзац с одним эмодзи
    // раздвигает соседние.
    CGFloat lineHeight = font.lineHeight;

    CTParagraphStyleSetting settings[] = {
        { kCTParagraphStyleSpecifierMinimumLineHeight, sizeof(CGFloat), &lineHeight },
        { kCTParagraphStyleSpecifierMaximumLineHeight, sizeof(CGFloat), &lineHeight },
    };

    CTParagraphStyleRef style = CTParagraphStyleCreate(settings, 2);

    [result addAttribute:(NSString *)kCTParagraphStyleAttributeName
                   value:(__bridge id)style
                   range:whole];

    // Ссылки — синим и с подчёркиванием: цвета одного мало, на чёрно-белом
    // снимке экрана и при дальтонизме он не читается.
    CGColorRef linkColor = [VKTheme linkText].CGColor;
    NSNumber *underline = [NSNumber numberWithInt:kCTUnderlineStyleSingle];

    for (NSUInteger i = 0; i < links.count; i++) {
        NSRange range = [[[links objectAtIndex:i] objectForKey:@"range"] rangeValue];
        if (NSMaxRange(range) > text.length) continue;

        [result addAttribute:(NSString *)kCTForegroundColorAttributeName
                       value:(__bridge id)linkColor
                       range:range];
        [result addAttribute:(NSString *)kCTUnderlineStyleAttributeName
                       value:underline
                       range:range];
    }

    CFRelease(style);
    CFRelease(ctFont);

    return result;
}

#pragma mark - Размер

+ (CGFloat)heightForText:(NSString *)text font:(UIFont *)font width:(CGFloat)width {
    if (text.length == 0 || width <= 0) return 0.0;

    NSAttributedString *attributed = [self attributedText:text
                                                     font:font
                                                    color:[VKTheme primaryText]
                                                    links:nil];
    if (attributed == nil) return 0.0;

    CTFramesetterRef setter =
        CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)attributed);

    CFRange fitted;
    CGSize size = CTFramesetterSuggestFrameSizeWithConstraints(
        setter, CFRangeMake(0, 0), NULL, CGSizeMake(width, CGFLOAT_MAX), &fitted);

    CFRelease(setter);

    // Округление вверх: дробная высота обрезает последнюю строку
    // на пол-пикселя, и это видно.
    return ceilf(size.height) + 1.0;
}

#pragma mark - Жизнь вида

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;

    self.backgroundColor = [UIColor clearColor];
    self.userInteractionEnabled = YES;
    self.contentMode = UIViewContentModeRedraw;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(tapped:)];
    [self addGestureRecognizer:tap];

    return self;
}

- (void)setText:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    _text = [text copy];
    _font = font;
    _color = color;

    _links = [VKLinkedTextView linksIn:_text];
    _attributed = [VKLinkedTextView attributedText:_text font:font color:color links:_links];

    [self setNeedsDisplay];
}

#pragma mark - Рисование

- (void)drawRect:(CGRect)rect {
    if (_attributed == nil) return;

    CGContextRef context = UIGraphicsGetCurrentContext();

    // CoreText рисует снизу вверх — переворачиваем холст целиком.
    CGContextSetTextMatrix(context, CGAffineTransformIdentity);
    CGContextTranslateCTM(context, 0, self.bounds.size.height);
    CGContextScaleCTM(context, 1.0, -1.0);

    CTFramesetterRef setter =
        CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)_attributed);

    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddRect(path, NULL, self.bounds);

    CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, NULL);
    CTFrameDraw(frame, context);

    CFRelease(frame);
    CGPathRelease(path);
    CFRelease(setter);
}

#pragma mark - Нажатие

/// Номер символа под точкой нажатия — или NSNotFound, если мимо текста.
- (NSUInteger)characterAtPoint:(CGPoint)point {
    if (_attributed == nil) return NSNotFound;

    CTFramesetterRef setter =
        CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)_attributed);

    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddRect(path, NULL, self.bounds);

    CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, NULL);
    CFArrayRef lines = CTFrameGetLines(frame);

    CFIndex count = CFArrayGetCount(lines);
    NSUInteger found = NSNotFound;

    if (count > 0) {
        CGPoint origins[count];
        CTFrameGetLineOrigins(frame, CFRangeMake(0, count), origins);

        // Точка приходит в обычных координатах, а строки лежат
        // в перевёрнутых — приводим к ним.
        CGPoint flipped = CGPointMake(point.x, self.bounds.size.height - point.y);

        for (CFIndex i = 0; i < count; i++) {
            CTLineRef line = CFArrayGetValueAtIndex(lines, i);

            CGFloat ascent = 0, descent = 0, leading = 0;
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading);

            CGFloat top = origins[i].y + ascent;
            CGFloat bottom = origins[i].y - descent;

            if (flipped.y > top || flipped.y < bottom) continue;

            CGPoint inLine = CGPointMake(flipped.x - origins[i].x, 0);
            CFIndex index = CTLineGetStringIndexForPosition(line, inLine);

            if (index >= 0) found = (NSUInteger)index;
            break;
        }
    }

    CFRelease(frame);
    CGPathRelease(path);
    CFRelease(setter);

    return found;
}

- (void)tapped:(UITapGestureRecognizer *)recognizer {
    NSUInteger index = [self characterAtPoint:[recognizer locationInView:self]];

    if (index != NSNotFound) {
        for (NSUInteger i = 0; i < _links.count; i++) {
            NSDictionary *link = [_links objectAtIndex:i];
            NSRange range = [[link objectForKey:@"range"] rangeValue];

            if (!NSLocationInRange(index, range)) continue;

            if (self.onLink != nil) self.onLink([link objectForKey:@"url"]);
            return;
        }
    }

    if (self.onText != nil) self.onText();
}

@end
