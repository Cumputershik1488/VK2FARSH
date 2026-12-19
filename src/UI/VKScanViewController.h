//
//  VKScanViewController.h
//  VK2U — камера, читающая QR-код.
//
//  Кадры берутся `AVCaptureVideoDataOutput` (есть с iOS 4), а распознаёт их
//  свой разбор — src/Core/Util/vk_qr_decode.c. Системного распознавания
//  на iOS 5 нет вовсе: `AVCaptureMetadataOutput` появился только в iOS 7.
//
//  Кадры приходят в формате 420v: первая плоскость — яркость, байт на точку.
//  Это ровно то, что нужно разбору, и никакого перевода цветов не требуется.
//

#import <UIKit/UIKit.h>

@interface VKScanViewController : UIViewController

/// Зовётся один раз, когда код прочитан. Экран к этому мигу уже закрывается.
@property (nonatomic, copy) void (^onCode)(NSString *text);

/// Есть ли на устройстве камера вообще: на iPad первого поколения её нет,
/// и там остаётся только ввод кода руками.
+ (BOOL)cameraAvailable;

@end
