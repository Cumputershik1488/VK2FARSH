//
//  VKQRCode.m
//

#import "VKQRCode.h"

#include "vk_qr.h"

/// Тихая зона — четыре модуля, как велит стандарт.
static const int VKQRQuietZone = 4;

@implementation VKQRCode

+ (UIImage *)imageWithString:(NSString *)text side:(CGFloat)side {
    if (text.length == 0 || side < 16.0) return nil;

    NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (utf8.length == 0) return nil;

    vk_qr_t code;
    if (!vk_qr_encode((const unsigned char *)utf8.bytes, (int)utf8.length, &code)) {
        NSLog(@"[VK2U/QR] не закодировалось, %lu байт", (unsigned long)utf8.length);
        return nil;
    }

    int modules = code.size + VKQRQuietZone * 2;

    // Масштаб — целым числом точек на модуль. Дробный масштаб означает, что
    // соседние модули получат разную ширину: на глаз незаметно, а сканер
    // на этом спотыкается.
    CGFloat scale = [UIScreen mainScreen].scale > 0 ? [UIScreen mainScreen].scale : 1.0;
    int pixelsPerModule = (int)((side * scale) / modules);
    if (pixelsPerModule < 1) pixelsPerModule = 1;

    int pixels = pixelsPerModule * modules;
    CGSize size = CGSizeMake(pixels / scale, pixels / scale);

    // UIGraphicsBeginImageContextWithOptions — с iOS 4, годится.
    UIGraphicsBeginImageContextWithOptions(size, YES, scale);
    CGContextRef context = UIGraphicsGetCurrentContext();

    CGContextSetShouldAntialias(context, NO);
    CGContextSetInterpolationQuality(context, kCGInterpolationNone);

    CGContextSetFillColorWithColor(context, [UIColor whiteColor].CGColor);
    CGContextFillRect(context, CGRectMake(0, 0, size.width, size.height));

    CGContextSetFillColorWithColor(context, [UIColor blackColor].CGColor);

    CGFloat step = (CGFloat)pixelsPerModule / scale;

    for (int row = 0; row < code.size; row++) {
        for (int column = 0; column < code.size; column++) {
            if (!vk_qr_module(&code, row, column)) continue;

            CGRect rect = CGRectMake((column + VKQRQuietZone) * step,
                                     (row + VKQRQuietZone) * step,
                                     step, step);
            CGContextFillRect(context, rect);
        }
    }

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return image;
}

@end
