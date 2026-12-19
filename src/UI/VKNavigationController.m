//
//  VKNavigationController.m
//

#import "VKNavigationController.h"
#import "VKTheme.h"

@interface VKNavigationController () <UIGestureRecognizerDelegate>
@end

@implementation VKNavigationController

- (void)viewDidLoad {
    [super viewDidLoad];

    // Жест назад остаётся нашим, но с условием: на первом экране стопки
    // уходить некуда, а начатый там жест вешал всю навигацию — известная
    // беда iOS 7 при чужом делегате.
    if ([self respondsToSelector:@selector(interactivePopGestureRecognizer)]) {
        self.interactivePopGestureRecognizer.delegate = self;
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    return self.viewControllers.count > 1;
}

- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    UIViewController *previous = self.topViewController;

    if (previous != nil) {
        [VKTheme installBackButtonOn:controller
                            previous:previous
                              target:self
                              action:@selector(goBack)];
    }

    [super pushViewController:controller animated:animated];
}

- (void)goBack {
    [self popViewControllerAnimated:YES];
}

@end
