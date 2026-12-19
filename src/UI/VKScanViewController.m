//
//  VKScanViewController.m
//

#import "VKScanViewController.h"
#import "VKTheme.h"

#import <AVFoundation/AVFoundation.h>

#include "vk_qr_decode.h"

/// Сколько кадров пропускать между попытками разбора.
///
/// Камера отдаёт тридцать кадров в секунду, а разбор кадра на iPhone 4
/// занимает десятки миллисекунд. Разбирать каждый — значит занять процессор
/// целиком и получить рваную картинку в видоискателе; каждый третий
/// незаметен для человека и не мешает наводить.
static const int VKScanEveryFrame = 3;

@interface VKScanViewController () <AVCaptureVideoDataOutputSampleBufferDelegate>
@end

/**
 * Поворот картинки у слоя предпросмотра на iOS 5.
 *
 * Там это свойство самого слоя; в iOS 6 его заменили на
 * `connection.videoOrientation`, а из нынешних SDK убрали вовсе —
 * поэтому объявляем сами и зовём только после проверки respondsToSelector.
 */
@interface AVCaptureVideoPreviewLayer (VKLegacyOrientation)
- (void)setOrientation:(AVCaptureVideoOrientation)orientation;
@end

@implementation VKScanViewController {
    AVCaptureSession *_session;
    AVCaptureVideoPreviewLayer *_preview;
    dispatch_queue_t _queue;

    UIView *_frameView;
    UILabel *_hint;

    int _skip;
    BOOL _done;
}

+ (BOOL)cameraAvailable {
    // Классы AVFoundation есть везде, а вот камеры может не быть —
    // например, на iPad первого поколения.
    Class deviceClass = NSClassFromString(@"AVCaptureDevice");
    if (deviceClass == nil) return NO;

    return [deviceClass defaultDeviceWithMediaType:AVMediaTypeVideo] != nil;
}

#pragma mark - Сборка

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Наведите на код";
    self.view.backgroundColor = [UIColor blackColor];

    _queue = dispatch_queue_create("ru.computershik.vk2u.scan", DISPATCH_QUEUE_SERIAL);

    [self buildSession];

    // Рамка-подсказка: внутрь неё человек и наводит код. На разбор она
    // не влияет — ищем по всему кадру, — но без неё непонятно, куда целиться.
    _frameView = [[UIView alloc] initWithFrame:CGRectZero];
    _frameView.layer.borderColor = [UIColor whiteColor].CGColor;
    _frameView.layer.borderWidth = 2.0;
    _frameView.layer.cornerRadius = 8.0;
    _frameView.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_frameView];

    _hint = [[UILabel alloc] initWithFrame:CGRectZero];
    _hint.text = @"Откройте «Вход по QR-коду» на компьютере "
                  "и наведите камеру на код";
    _hint.textColor = [UIColor whiteColor];
    _hint.font = [VKTheme subtitleFont];
    _hint.textAlignment = NSTextAlignmentCenter;
    _hint.numberOfLines = 0;
    _hint.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_hint];

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Отмена"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(cancel)];
}

- (void)buildSession {
    NSError *error = nil;

    AVCaptureDevice *camera = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    if (camera == nil) return;

    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:camera
                                                                        error:&error];
    if (input == nil) {
        NSLog(@"[VK2U/скан] камера не открылась: %@", error.localizedDescription);
        return;
    }

    _session = [[AVCaptureSession alloc] init];

    // 640×480 хватает: код занимает половину кадра, это больше десяти точек
    // на модуль. Брать больше — значит разбирать вчетверо больше данных
    // на каждом кадре и греть телефон впустую.
    if ([_session canSetSessionPreset:AVCaptureSessionPreset640x480]) {
        _session.sessionPreset = AVCaptureSessionPreset640x480;
    }

    if ([_session canAddInput:input]) [_session addInput:input];

    AVCaptureVideoDataOutput *output = [[AVCaptureVideoDataOutput alloc] init];

    // 420v: первая плоскость — сплошная яркость, ровно то, что нужно разбору.
    // Просить BGRA значило бы гонять вчетверо больше байт и потом всё равно
    // сводить их в серое.
    output.videoSettings = [NSDictionary dictionaryWithObject:
        [NSNumber numberWithUnsignedInt:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
                                                       forKey:(id)kCVPixelBufferPixelFormatTypeKey];

    // Опоздавшие кадры выбрасываются: разбор не поспевает за камерой,
    // и очередь из кадров превратилась бы в растущую задержку.
    output.alwaysDiscardsLateVideoFrames = YES;

    [output setSampleBufferDelegate:self queue:_queue];

    if ([_session canAddOutput:output]) [_session addOutput:output];

    _preview = [AVCaptureVideoPreviewLayer layerWithSession:_session];
    _preview.videoGravity = AVLayerVideoGravityResizeAspectFill;
    [self.view.layer insertSublayer:_preview atIndex:0];
}

/**
 * Развернуть картинку камеры так, как повёрнут экран.
 *
 * Камера снимает в своей системе координат, и слой предпросмотра сам
 * за поворотом экрана не следит: в альбомном режиме картинка оставалась
 * книжной и оказывалась лежащей на боку. Это особенно заметно на iPad,
 * где альбомный режим — основной.
 *
 * Способов два, и оба нужны: до iOS 6 поворот задавался свойством слоя,
 * с iOS 6 — соединением. Проверяем, что доступно, и пользуемся.
 */
- (void)applyPreviewOrientation {
    if (_preview == nil) return;

    UIInterfaceOrientation screen = [UIApplication sharedApplication].statusBarOrientation;
    AVCaptureVideoOrientation video = AVCaptureVideoOrientationPortrait;

    switch (screen) {
        case UIInterfaceOrientationLandscapeLeft:
            video = AVCaptureVideoOrientationLandscapeLeft;
            break;
        case UIInterfaceOrientationLandscapeRight:
            video = AVCaptureVideoOrientationLandscapeRight;
            break;
        case UIInterfaceOrientationPortraitUpsideDown:
            video = AVCaptureVideoOrientationPortraitUpsideDown;
            break;
        default:
            video = AVCaptureVideoOrientationPortrait;
            break;
    }

    if ([_preview respondsToSelector:@selector(connection)]) {
        AVCaptureConnection *connection = [_preview connection];

        if ([connection isVideoOrientationSupported]) {
            connection.videoOrientation = video;
            return;
        }
    }

    if ([_preview respondsToSelector:@selector(setOrientation:)]) {
        [_preview setOrientation:video];
    }
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    CGRect bounds = self.view.bounds;
    _preview.frame = bounds;

    // Поворот применяется здесь же: раскладка случается и при появлении
    // экрана, и после каждого поворота устройства.
    [self applyPreviewOrientation];

    CGFloat side = MIN(bounds.size.width, bounds.size.height) * 0.72;
    _frameView.frame = CGRectMake((bounds.size.width - side) / 2.0,
                                  (bounds.size.height - side) / 2.0 - 20.0,
                                  side, side);

    _hint.frame = CGRectMake(20, CGRectGetMaxY(_frameView.frame) + 16,
                             bounds.size.width - 40, 44);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    _done = NO;
    if (_session != nil && !_session.isRunning) [_session startRunning];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];

    if (_session != nil && _session.isRunning) [_session stopRunning];
}

- (void)cancel {
    if (self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissModalViewControllerAnimated:YES];
    }
}

#pragma mark - Кадры

- (void)captureOutput:(AVCaptureOutput *)output
didOutputSampleBuffer:(CMSampleBufferRef)buffer
       fromConnection:(AVCaptureConnection *)connection {
    if (_done) return;

    if (++_skip < VKScanEveryFrame) return;
    _skip = 0;

    CVImageBufferRef image = CMSampleBufferGetImageBuffer(buffer);
    if (image == NULL) return;

    CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly);

    {
        // Нулевая плоскость — яркость. Именно её и читает разбор.
        unsigned char *pixels = (unsigned char *)CVPixelBufferGetBaseAddressOfPlane(image, 0);
        size_t width = CVPixelBufferGetWidthOfPlane(image, 0);
        size_t height = CVPixelBufferGetHeightOfPlane(image, 0);
        size_t stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0);

        char text[512];
        int length = 0;

        if (pixels != NULL) {
            length = vk_qr_decode(pixels, (int)width, (int)height, (int)stride,
                                  text, (int)sizeof(text));
        }

        if (length > 0) {
            NSString *found = [[NSString alloc] initWithBytes:text
                                                       length:(NSUInteger)length
                                                     encoding:NSUTF8StringEncoding];
            if (found.length > 0) {
                _done = YES;

                dispatch_async(dispatch_get_main_queue(), ^{
                    NSLog(@"[VK2U/скан] прочитано: %@", found);
                    [self report:found];
                });
            }
        }
    }

    CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
}

- (void)report:(NSString *)text {
    [_session stopRunning];

    // Короткая отдача: без неё непонятно, сработало ли — картинка
    // в видоискателе просто замирает.
    _frameView.layer.borderColor = [UIColor greenColor].CGColor;

    if (self.onCode != nil) self.onCode(text);
}

#pragma mark - Прочее

/*
 * Поворот разрешён — как и всему приложению.
 *
 * Раньше сканер держался книжного режима, и на iPhone это работало:
 * система просто не поворачивала экран. На iPad же приложение обязано
 * уметь все повороты, и запрет здесь ни на что не влиял — экран всё
 * равно поворачивался, а картинка камеры оставалась книжной и потому
 * ложилась на бок.
 */
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    return orientation != UIInterfaceOrientationPortraitUpsideDown;
}

- (BOOL)shouldAutorotate { return YES; }

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAllButUpsideDown;
}

- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)orientation {
    [super didRotateFromInterfaceOrientation:orientation];

    // Полоса состояния к этому времени уже повёрнута — только теперь
    // видно, куда разворачивать картинку.
    [self applyPreviewOrientation];
}

@end
