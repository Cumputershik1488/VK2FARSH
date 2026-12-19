//
//  VKVideoFullscreenController.m
//

#import "VKVideoFullscreenController.h"
#import "VKVideoPlayerView.h"

@implementation VKVideoFullscreenController

@synthesize player = _player;

- (id)initWithPlayer:(VKVideoPlayerView *)player {
    self = [super init];
    if (self == nil) return nil;

    _player = player;

    /*
     * Просим себе весь экран, включая полоску под полосой состояния.
     *
     * До iOS 7 вид контроллера занимает не окно, а «область содержимого» —
     * окно без этой полоски. Полосу состояния мы прячем, но система
     * вид от этого не растягивает, и сверху остаётся незакрытая белая
     * лента. С iOS 7 вид и так во весь экран, а свойства этого
     * в нынешних SDK уже нет — поэтому через runtime.
     */
    SEL wants = @selector(setWantsFullScreenLayout:);

    if ([self respondsToSelector:wants]) {
        NSMethodSignature *signature = [self methodSignatureForSelector:wants];
        NSInvocation *call = [NSInvocation invocationWithMethodSignature:signature];

        BOOL yes = YES;

        [call setSelector:wants];
        [call setArgument:&yes atIndex:2];
        [call invokeWithTarget:self];
    }

    if ([self respondsToSelector:@selector(setModalPresentationStyle:)]) {
        self.modalPresentationStyle = UIModalPresentationFullScreen;
    }

    return self;
}

- (void)loadView {
    UIView *view = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    view.backgroundColor = [UIColor blackColor];
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    self.view = view;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    _player.frame = self.view.bounds;
    _player.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    [self.view addSubview:_player];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    _player.fullscreen = YES;

    [[UIApplication sharedApplication] setStatusBarHidden:YES
                                            withAnimation:UIStatusBarAnimationFade];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];

    _player.fullscreen = NO;

    [[UIApplication sharedApplication] setStatusBarHidden:NO
                                            withAnimation:UIStatusBarAnimationFade];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    _player.frame = self.view.bounds;
}

#pragma mark - Повороты

/// Развёрнутый кадр поворачивается как угодно: запись могли снять
/// и стоя, и лёжа, а держать телефон человек будет как ему удобно.
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    return orientation != UIInterfaceOrientationPortraitUpsideDown
        || UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad;
}

- (BOOL)shouldAutorotate { return YES; }

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad
        ? UIInterfaceOrientationMaskAll
        : UIInterfaceOrientationMaskAllButUpsideDown;
}

@end
