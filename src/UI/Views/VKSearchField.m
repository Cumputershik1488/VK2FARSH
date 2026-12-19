//
//  VKSearchField.m
//

#import "VKSearchField.h"
#import "VKTheme.h"

/// Сколько ждать после последней буквы. Полсекунды — примерно пауза
/// между словами при обычном наборе: дольше кажется, что поиск «залип».
static const NSTimeInterval VKSearchDelay = 0.5;

@interface VKSearchField () <UISearchBarDelegate>
@end

@implementation VKSearchField {
    NSTimer *_pending;
}

+ (CGFloat)height { return 44.0; }

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;

    self.delegate = self;
    self.placeholder = @"Поиск";
    self.autocorrectionType = UITextAutocorrectionTypeNo;
    self.autocapitalizationType = UITextAutocapitalizationTypeNone;

    // Цвет полосы на iOS 5–6 задаётся оттенком, а не фоном: в этих
    // версиях у неё своя градиентная отрисовка, и backgroundColor
    // на ней не виден вовсе.
    if ([self respondsToSelector:@selector(setTintColor:)]) {
        self.tintColor = [VKTheme pageBackground];
    }

    // В духе iOS 6 на iOS 7+ градиент дорисовывается: сама полоса поиска
    // там уже плоская. Поле — белая капсула с серой рамкой, как было.
    if ([VKTheme drawsOwnChrome]
            && [self respondsToSelector:@selector(setSearchFieldBackgroundImage:forState:)]) {
        UIColor *base = [VKTheme color:[VKTheme pageBackground] shiftedBy:-0.03];

        self.backgroundImage = [VKTheme gradientFrom:[VKTheme color:base shiftedBy:0.04]
                                                  to:[VKTheme color:base shiftedBy:-0.06]
                                              height:[VKSearchField height]
                                                edge:[VKTheme color:base shiftedBy:-0.22]
                                            atBottom:YES];

        [self setSearchFieldBackgroundImage:[VKTheme capsuleWithColor:[UIColor whiteColor]
                                                               radius:14.0
                                                               height:29.0
                                                              pressed:YES]
                                   forState:UIControlStateNormal];
    }

    return self;
}

- (void)dealloc {
    [_pending invalidate];
}

#pragma mark - Задержка

- (void)scheduleFor:(NSString *)text {
    [_pending invalidate];

    _pending = [NSTimer scheduledTimerWithTimeInterval:VKSearchDelay
                                                target:self
                                              selector:@selector(fire:)
                                              userInfo:[text copy]
                                               repeats:NO];
}

- (void)fire:(NSTimer *)timer {
    _pending = nil;

    if (self.onQuery != nil) self.onQuery([timer userInfo]);
}

#pragma mark - UISearchBarDelegate

- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    // Стёрли всё — возвращаем обычный список сразу, без выжидания:
    // ждать возврата к тому, что уже было, незачем.
    if (text.length == 0) {
        [_pending invalidate];
        _pending = nil;

        if (self.onQuery != nil) self.onQuery(@"");
        return;
    }

    [self scheduleFor:text];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    [_pending invalidate];
    _pending = nil;

    [bar resignFirstResponder];

    if (self.onQuery != nil) self.onQuery(bar.text);
}

- (void)searchBarCancelButtonClicked:(UISearchBar *)bar {
    bar.text = @"";
    [bar resignFirstResponder];

    if (self.onQuery != nil) self.onQuery(@"");
}

- (void)searchBarTextDidBeginEditing:(UISearchBar *)bar {
    [bar setShowsCancelButton:YES animated:YES];
}

- (void)searchBarTextDidEndEditing:(UISearchBar *)bar {
    [bar setShowsCancelButton:NO animated:YES];
}

@end
