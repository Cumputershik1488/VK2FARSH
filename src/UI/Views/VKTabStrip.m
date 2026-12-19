//
//  VKTabStrip.m
//

#import "VKTabStrip.h"
#import "VKTheme.h"

static const CGFloat VKTabStripHeight = 42.0;
static const CGFloat VKTabUnderline = 3.0;

@implementation VKTabStrip {
    NSArray *_titles;
    NSMutableArray *_buttons;
    UIView *_underline;
}

+ (CGFloat)height { return VKTabStripHeight; }

- (id)initWithTitles:(NSArray *)titles {
    self = [super initWithFrame:CGRectMake(0, 0, 320, VKTabStripHeight)];
    if (self == nil) return nil;

    self.backgroundColor = [VKTheme blue];
    _buttons = [NSMutableArray array];

    // В духе iOS 6 полоса вкладок продолжает полосу заголовка: тот же
    // синий, но с градиентом и тёмной линией снизу.
    if ([VKTheme skeuomorphic]) {
        UIColor *base = [VKTheme color:[VKTheme blue] shiftedBy:-0.04];
        UIImageView *shade = [[UIImageView alloc] initWithImage:
            [VKTheme gradientFrom:[VKTheme color:base shiftedBy:0.05]
                               to:[VKTheme color:base shiftedBy:-0.06]
                           height:VKTabStripHeight
                             edge:[VKTheme color:base shiftedBy:-0.25]
                         atBottom:YES]];
        shade.frame = self.bounds;
        shade.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:shade];
    }

    _underline = [[UIView alloc] initWithFrame:CGRectZero];
    _underline.backgroundColor = [UIColor whiteColor];
    [self addSubview:_underline];

    [self setTitles:titles];

    return self;
}

- (void)setTitles:(NSArray *)titles {
    _titles = titles;

    for (UIButton *button in _buttons) [button removeFromSuperview];
    [_buttons removeAllObjects];

    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

        // Названия вкладок во ВКонтакте набраны прописными — это заметная
        // часть его облика, и текст сюда приходит в обычном виде.
        [button setTitle:[[titles objectAtIndex:i] uppercaseString]
                forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
        button.tag = (NSInteger)i;

        // Вдавленные буквы — тень на точку вверх, как у заголовка.
        if ([VKTheme skeuomorphic]) {
            [button setTitleShadowColor:[UIColor colorWithWhite:0.0 alpha:0.35]
                               forState:UIControlStateNormal];
            button.titleLabel.shadowOffset = CGSizeMake(0, -1.0);
        }
        [button addTarget:self action:@selector(tabTapped:)
         forControlEvents:UIControlEventTouchUpInside];

        [self addSubview:button];
        [_buttons addObject:button];
    }

    [self applySelection];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    if (_buttons.count == 0) return;

    CGFloat width = self.bounds.size.width / (CGFloat)_buttons.count;

    for (NSUInteger i = 0; i < _buttons.count; i++) {
        UIButton *button = [_buttons objectAtIndex:i];
        button.frame = CGRectMake(width * i, 0, width, VKTabStripHeight - VKTabUnderline);
    }

    [self moveUnderlineAnimated:NO];
}

- (void)moveUnderlineAnimated:(BOOL)animated {
    if (_buttons.count == 0) return;

    CGFloat width = self.bounds.size.width / (CGFloat)_buttons.count;
    CGRect frame = CGRectMake(width * _selectedIndex, VKTabStripHeight - VKTabUnderline,
                              width, VKTabUnderline);

    if (!animated) {
        _underline.frame = frame;
        return;
    }

    [UIView animateWithDuration:0.2 animations:^{ _underline.frame = frame; }];
}

- (void)applySelection {
    for (NSUInteger i = 0; i < _buttons.count; i++) {
        UIButton *button = [_buttons objectAtIndex:i];
        BOOL current = ((NSInteger)i == _selectedIndex);

        [button setTitleColor:(current ? [UIColor whiteColor]
                                       : [UIColor colorWithWhite:1.0 alpha:0.6])
                     forState:UIControlStateNormal];
    }
}

- (void)setSelectedIndex:(NSInteger)selectedIndex {
    if (selectedIndex < 0 || selectedIndex >= (NSInteger)_buttons.count) return;

    _selectedIndex = selectedIndex;
    [self applySelection];
    [self moveUnderlineAnimated:YES];
}

- (void)tabTapped:(UIButton *)button {
    if (button.tag == _selectedIndex) return;

    self.selectedIndex = button.tag;

    if (self.onSelect != nil) self.onSelect(button.tag);
}

@end
