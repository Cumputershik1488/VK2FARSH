//
//  VKPhotoViewerController.m
//

#import "VKPhotoViewerController.h"
#import "VKAttachment.h"
#import "VKImageLoader.h"
#import "VKTheme.h"
#import "VKIcons.h"

/// Зазор между снимками, чтобы при листании они не слипались.
static const CGFloat VKViewerGap = 20.0;

@interface VKPhotoViewerController () <UIScrollViewDelegate>
@end

@implementation VKPhotoViewerController {
    NSArray *_attachments;
    NSInteger _index;

    UIScrollView *_pager;
    NSMutableArray *_pages;         // UIScrollView на каждую фотографию
    UILabel *_counter;
    UIButton *_close;
    UIButton *_save;
    UIActivityIndicatorView *_spinner;
}

- (id)initWithAttachments:(NSArray *)attachments startIndex:(NSInteger)index {
    self = [super init];
    if (self) {
        _attachments = attachments;
        _index = index;
        _pages = [NSMutableArray array];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = [UIColor blackColor];

    _pager = [[UIScrollView alloc] initWithFrame:[self pagerFrame]];
    _pager.pagingEnabled = YES;
    _pager.showsHorizontalScrollIndicator = NO;
    _pager.delegate = self;
    _pager.backgroundColor = [UIColor blackColor];
    [self.view addSubview:_pager];

    for (NSUInteger i = 0; i < _attachments.count; i++) {
        UIScrollView *page = [[UIScrollView alloc] initWithFrame:CGRectZero];
        page.delegate = self;
        page.showsHorizontalScrollIndicator = NO;
        page.showsVerticalScrollIndicator = NO;

        // Приближение до четырёх раз: больше не имеет смысла — фотографии
        // ВКонтакте и так приходят не крупнее 2560 точек по длинной стороне.
        page.minimumZoomScale = 1.0;
        page.maximumZoomScale = 4.0;
        page.tag = 100 + (NSInteger)i;

        UIImageView *image = [[UIImageView alloc] initWithFrame:page.bounds];
        image.contentMode = UIViewContentModeScaleAspectFit;
        image.tag = 1;
        [page addSubview:image];

        // Двойное нажатие приближает и возвращает обратно — так же ведёт
        // себя системная «Фотоплёнка», и от просмотрщика этого ждут.
        UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc]
                                             initWithTarget:self action:@selector(handleDoubleTap:)];
        doubleTap.numberOfTapsRequired = 2;
        [page addGestureRecognizer:doubleTap];

        UITapGestureRecognizer *singleTap = [[UITapGestureRecognizer alloc]
                                             initWithTarget:self action:@selector(close)];
        [singleTap requireGestureRecognizerToFail:doubleTap];
        [page addGestureRecognizer:singleTap];

        [_pager addSubview:page];
        [_pages addObject:page];
    }

    _counter = [[UILabel alloc] initWithFrame:CGRectZero];
    _counter.textColor = [UIColor whiteColor];
    _counter.font = [VKTheme subtitleFont];
    _counter.textAlignment = NSTextAlignmentCenter;
    _counter.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_counter];

    _close = [UIButton buttonWithType:UIButtonTypeCustom];
    [_close setImage:[VKIcons iconNamed:@"back" size:22.0 color:[UIColor whiteColor]]
            forState:UIControlStateNormal];
    [_close addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_close];

    // Сохранение — в «Фотоплёнку», а не в свой склад: снимку место там,
    // где его ищут, то есть рядом с остальными фотографиями телефона.
    _save = [UIButton buttonWithType:UIButtonTypeCustom];
    [_save setImage:[VKIcons iconNamed:@"download" size:22.0 color:[UIColor whiteColor]]
           forState:UIControlStateNormal];
    [_save addTarget:self action:@selector(saveCurrent)
    forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_save];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                UIActivityIndicatorViewStyleWhiteLarge];
    [self.view addSubview:_spinner];

    [self layoutPages];
    [self loadVisible];
}

- (CGRect)pagerFrame {
    CGRect frame = self.view.bounds;
    frame.size.width += VKViewerGap;
    return frame;
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    [self layoutPages];
}

- (void)layoutPages {
    CGSize size = self.view.bounds.size;
    CGFloat pageWidth = size.width + VKViewerGap;

    _pager.frame = [self pagerFrame];
    _pager.contentSize = CGSizeMake(pageWidth * _attachments.count, size.height);

    for (NSUInteger i = 0; i < _pages.count; i++) {
        UIScrollView *page = [_pages objectAtIndex:i];

        // Приближение сбрасывается при пересчёте раскладки: иначе после
        // поворота экрана снимок остаётся сдвинутым неизвестно куда.
        page.zoomScale = 1.0;
        page.frame = CGRectMake(pageWidth * i, 0, size.width, size.height);

        UIView *image = [page viewWithTag:1];
        image.frame = page.bounds;
    }

    _pager.contentOffset = CGPointMake(pageWidth * _index, 0);

    _counter.frame = CGRectMake(0, size.height - 40, size.width, 20);
    _close.frame = CGRectMake(8, 24, 40, 40);
    _save.frame = CGRectMake(size.width - 48, 24, 40, 40);
    _spinner.center = CGPointMake(size.width / 2.0, size.height / 2.0);

    [self updateCounter];
}

- (void)updateCounter {
    _counter.text = _attachments.count > 1
        ? [NSString stringWithFormat:@"%ld из %lu", (long)(_index + 1),
           (unsigned long)_attachments.count]
        : @"";
}

#pragma mark - Загрузка

/// Грузится видимая фотография и соседние: так листание вперёд не упирается
/// в ожидание, а память не забивается десятком снимков сразу.
- (void)loadVisible {
    for (NSInteger i = _index - 1; i <= _index + 1; i++) {
        if (i < 0 || i >= (NSInteger)_attachments.count) continue;

        UIScrollView *page = [_pages objectAtIndex:(NSUInteger)i];
        UIImageView *view = (UIImageView *)[page viewWithTag:1];
        if (view.image != nil) continue;

        VKAttachment *attachment = [_attachments objectAtIndex:(NSUInteger)i];

        // Сначала показываем то, что уже есть в кэше (превью из переписки),
        // и только потом заменяем его полным размером: так снимок появляется
        // сразу, пусть и не в лучшем качестве.
        UIImage *ready = [VKImageLoader cachedImageForURL:attachment.previewURL];
        if (ready != nil) view.image = ready;

        if (i == _index && view.image == nil) [_spinner startAnimating];

        NSString *full = attachment.url.length > 0 ? attachment.url : attachment.previewURL;

        [VKImageLoader loadURL:full completion:^(UIImage *image) {
            if (image != nil) view.image = image;
            if (i == _index) [_spinner stopAnimating];
        }];
    }
}

#pragma mark - Сохранение

/// Снимок берётся тот, что на экране, и уже загруженный: качать его
/// второй раз ради сохранения незачем — он лежит в памяти.
- (void)saveCurrent {
    if (_index < 0 || _index >= (NSInteger)_pages.count) return;

    UIScrollView *page = [_pages objectAtIndex:(NSUInteger)_index];
    UIImage *image = ((UIImageView *)[page viewWithTag:1]).image;

    if (image == nil) {
        [self say:@"Фотография ещё не загрузилась"];
        return;
    }

    UIImageWriteToSavedPhotosAlbum(image, self,
        @selector(image:didFinishSavingWithError:contextInfo:), NULL);
}

- (void)image:(UIImage *)image
    didFinishSavingWithError:(NSError *)error
                 contextInfo:(void *)context {

    if (error != nil) {
        // Отказ здесь почти всегда один и тот же: человек не дал доступа
        // к «Фотоплёнке». Своими словами об этом и говорим.
        NSLog(@"[VK2U/фото] не сохранилось: %@", error.localizedDescription);
        [self say:@"Не получилось сохранить. Проверьте доступ к фотографиям"];
        return;
    }

    [self say:@"Сохранено в фотографии"];
}

- (void)say:(NSString *)text {
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:nil
                                                    message:text
                                                   delegate:nil
                                          cancelButtonTitle:@"Понятно"
                                          otherButtonTitles:nil];
    [alert show];
}

#pragma mark - Листание и приближение

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    if (scrollView == _pager) return nil;
    return [scrollView viewWithTag:1];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != _pager) return;

    CGFloat pageWidth = self.view.bounds.size.width + VKViewerGap;
    NSInteger current = (NSInteger)((scrollView.contentOffset.x + pageWidth / 2.0) / pageWidth);

    if (current == _index || current < 0 || current >= (NSInteger)_attachments.count) return;

    _index = current;
    [self updateCounter];
    [self loadVisible];
}

- (void)handleDoubleTap:(UITapGestureRecognizer *)recognizer {
    UIScrollView *page = (UIScrollView *)recognizer.view;

    if (page.zoomScale > 1.01) {
        [page setZoomScale:1.0 animated:YES];
        return;
    }

    // Приближаем к тому месту, куда нажали, а не к середине.
    CGPoint point = [recognizer locationInView:[page viewWithTag:1]];
    CGSize size = page.bounds.size;
    CGFloat scale = 2.5;

    CGRect target = CGRectMake(point.x - size.width / (scale * 2),
                               point.y - size.height / (scale * 2),
                               size.width / scale, size.height / scale);
    [page zoomToRect:target animated:YES];
}

- (void)close {
    [self dismissModalViewControllerAnimated:YES];
}

#pragma mark - Прочее

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    return YES;
}

- (BOOL)shouldAutorotate { return YES; }

- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }

// Полоса состояния прячется: снимок должен занимать весь экран.
- (BOOL)prefersStatusBarHidden { return YES; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[UIApplication sharedApplication] setStatusBarHidden:YES withAnimation:UIStatusBarAnimationFade];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationFade];
}

@end
