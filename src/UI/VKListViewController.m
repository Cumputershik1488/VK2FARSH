//
//  VKListViewController.m
//

#import "VKListViewController.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKApi.h"
#import "VKAppDelegate.h"
#import "VKDrawerController.h"

/// На сколько нужно оттянуть список, чтобы он обновился.
static const CGFloat VKPullThreshold = 64.0;

@implementation VKListViewController {
    UITableView *_tableView;

    UIView *_stateView;             // колесо, ошибка или пустота — всё поверх таблицы
    UILabel *_stateLabel;
    UIButton *_stateButton;
    UIActivityIndicatorView *_stateSpinner;

    UIView *_pullView;              // подсказка «потяните, чтобы обновить»
    UILabel *_pullLabel;
    UIActivityIndicatorView *_pullSpinner;

    UIView *_footerView;            // колесо внизу при подгрузке
    UIActivityIndicatorView *_footerSpinner;

    BOOL _loading;
    BOOL _refreshing;
    BOOL _loadedOnce;
}

@synthesize tableView = _tableView;

- (id)init {
    self = [super init];
    if (self) {
        _items = [NSMutableArray array];
        _pageSize = 30;
        _showsMenuButton = YES;
    }
    return self;
}

#pragma mark - Сборка

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = [VKTheme listBackground];

    // iOS 7+ по своей воле добавляет таблице отступ сверху, «чтобы она
    // не пряталась под полосой заголовка». Мы считаем этот отступ сами
    // (см. viewWillLayoutSubviews), и вместе получается вдвое больше
    // нужного: список начинается с пустой полосы в полтора сантиметра.
    if ([self respondsToSelector:@selector(setAutomaticallyAdjustsScrollViewInsets:)]) {
        self.automaticallyAdjustsScrollViewInsets = NO;
    }

    _tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                              style:UITableViewStylePlain];
    _tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth
                                | UIViewAutoresizingFlexibleHeight;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.separatorColor = [VKTheme separator];

    // В духе iOS 6 разделитель нарисован в подложке строки — таблица
    // своего не рисует, иначе их было бы два.
    if ([VKTheme skeuomorphic] && [self usesRowStyle]) {
        _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    }
    _tableView.backgroundColor = [VKTheme listBackground];

    [self.view addSubview:_tableView];

    [self buildPullView];
    [self buildFooter];
    [self buildStateView];

    if (_showsMenuButton) [self installMenuButton];

    [self reload];
}

- (BOOL)usesRowStyle {
    return YES;
}

- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self usesRowStyle]) [VKTheme applyListRowStyleTo:cell];
}

- (void)installMenuButton {
    // Вид кнопки решает тема: в духе iOS 6 она в капсуле, как системные.
    [VKTheme setLeftItem:[VKTheme barButtonWithIcon:@"menu" target:self
                                             action:@selector(toggleMenu)]
                 forItem:self.navigationItem];
}

- (void)toggleMenu {
    [[VKAppDelegate shared].drawer toggleMenu];
}

- (void)buildPullView {
    // Подсказка живёт над таблицей, за её верхним краем: когда список
    // оттягивают вниз, она выезжает из-под полосы заголовка.
    _pullView = [[UIView alloc] initWithFrame:
                 CGRectMake(0, -VKPullThreshold, self.view.bounds.size.width, VKPullThreshold)];
    _pullView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _pullView.backgroundColor = [UIColor clearColor];

    _pullLabel = [[UILabel alloc] initWithFrame:_pullView.bounds];
    _pullLabel.textAlignment = NSTextAlignmentCenter;
    _pullLabel.font = [VKTheme subtitleFont];
    _pullLabel.textColor = [VKTheme secondaryText];
    _pullLabel.backgroundColor = [UIColor clearColor];
    _pullLabel.text = @"Потяните, чтобы обновить";
    _pullLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_pullView addSubview:_pullLabel];

    _pullSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                    UIActivityIndicatorViewStyleGray];
    _pullSpinner.center = CGPointMake(_pullView.bounds.size.width / 2.0,
                                      VKPullThreshold / 2.0);
    _pullSpinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin
                                  | UIViewAutoresizingFlexibleRightMargin;
    [_pullView addSubview:_pullSpinner];

    [_tableView addSubview:_pullView];
}

- (void)buildFooter {
    _footerView = [[UIView alloc] initWithFrame:
                   CGRectMake(0, 0, self.view.bounds.size.width, 44)];

    _footerSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                      UIActivityIndicatorViewStyleGray];
    _footerSpinner.center = CGPointMake(_footerView.bounds.size.width / 2.0, 22);
    _footerSpinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin
                                    | UIViewAutoresizingFlexibleRightMargin;
    [_footerView addSubview:_footerSpinner];
}

- (void)buildStateView {
    _stateView = [[UIView alloc] initWithFrame:self.view.bounds];
    _stateView.autoresizingMask = UIViewAutoresizingFlexibleWidth
                                | UIViewAutoresizingFlexibleHeight;
    _stateView.backgroundColor = [VKTheme listBackground];

    _stateSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                     UIActivityIndicatorViewStyleGray];
    [_stateView addSubview:_stateSpinner];

    _stateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _stateLabel.textAlignment = NSTextAlignmentCenter;
    _stateLabel.font = [VKTheme subtitleFont];
    _stateLabel.textColor = [VKTheme secondaryText];
    _stateLabel.numberOfLines = 0;
    _stateLabel.backgroundColor = [UIColor clearColor];
    [_stateView addSubview:_stateLabel];

    _stateButton = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    [_stateButton setTitle:@"Ещё раз" forState:UIControlStateNormal];
    [_stateButton addTarget:self action:@selector(reload)
           forControlEvents:UIControlEventTouchUpInside];
    _stateButton.hidden = YES;
    [_stateView addSubview:_stateButton];

    [self.view addSubview:_stateView];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    CGFloat middle = height / 2.0 - 40.0;

    _stateSpinner.center = CGPointMake(width / 2.0, middle);
    _stateLabel.frame = CGRectMake(24, middle - 20, width - 48, 60);
    _stateButton.frame = CGRectMake((width - 140) / 2.0, middle + 48, 140, 36);

    // Отступ сверху: на iOS 7+ таблица начинается под полосой заголовка,
    // плюс то, что добавил наследник (обычно — полоса вкладок).
    CGFloat top = [VKTheme topInsetForViewController:self] + [self additionalTopInset];
    if (_tableView.contentInset.top != top) {
        _tableView.contentInset = UIEdgeInsetsMake(top, 0, 0, 0);
        _tableView.scrollIndicatorInsets = _tableView.contentInset;
        if (!_loadedOnce) _tableView.contentOffset = CGPointMake(0, -top);
    }

    // Подсказка прячется ровно за верхним краем видимой части списка.
    // Край этот — не ноль: список начинается под отступом, и подсказка,
    // оставленная на -VKPullThreshold, при отступе большем, чем она сама,
    // оказывалась на виду.
    _pullView.frame = CGRectMake(0, -top - VKPullThreshold, width, VKPullThreshold);
}

#pragma mark - Состояния

- (void)showSpinner {
    _stateView.hidden = NO;
    _stateLabel.text = @"";
    _stateButton.hidden = YES;
    [_stateSpinner startAnimating];
}

- (void)showMessage:(NSString *)message retry:(BOOL)retry {
    _stateView.hidden = NO;
    [_stateSpinner stopAnimating];
    _stateLabel.text = message;
    _stateButton.hidden = !retry;
}

- (void)hideState {
    _stateView.hidden = YES;
    [_stateSpinner stopAnimating];
}

#pragma mark - Загрузка

- (void)reload {
    if (_loading) return;
    _loading = YES;

    if (_items.count == 0) [self showSpinner];

    [self fetchFromOffset:0 completion:^(NSArray *fetched, BOOL more, NSError *error) {
        _loading = NO;
        [self endRefreshing];

        if (error != nil && fetched == nil) {
            if (_items.count == 0) {
                [self showMessage:[VKApi describeError:error] retry:YES];
            }
            return;
        }

        _loadedOnce = YES;
        self.hasMore = more;

        [_items removeAllObjects];
        if (fetched.count > 0) [_items addObjectsFromArray:fetched];

        [self updateFooter];
        [_tableView reloadData];
        [self itemsDidChange];

        if (_items.count == 0) {
            [self showMessage:[self emptyMessage] retry:NO];
        } else {
            [self hideState];
        }
    }];
}

- (void)loadMore {
    if (_loading || !_hasMore) return;
    _loading = YES;

    [_footerSpinner startAnimating];

    [self fetchFromOffset:(NSInteger)_items.count
               completion:^(NSArray *fetched, BOOL more, NSError *error) {
        _loading = NO;
        [_footerSpinner stopAnimating];

        if (fetched.count == 0) {
            // Пустая страница означает конец списка, даже если сервер
            // утверждает обратное: иначе список будет просить добавку вечно.
            self.hasMore = NO;
            [self updateFooter];
            return;
        }

        self.hasMore = more;

        [_items addObjectsFromArray:fetched];
        [self updateFooter];
        [_tableView reloadData];
        [self itemsDidChange];
    }];
}

- (void)updateFooter {
    _tableView.tableFooterView = _hasMore ? _footerView : [[UIView alloc] initWithFrame:CGRectZero];
}

#pragma mark - Протяжка

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != _tableView) return;

    CGFloat top = _tableView.contentInset.top;
    CGFloat pulled = -(scrollView.contentOffset.y + top);

    if (!_refreshing) {
        _pullLabel.text = pulled > VKPullThreshold
            ? @"Отпустите, чтобы обновить"
            : @"Потяните, чтобы обновить";
    }

    // Подгрузка снизу: начинаем за экран до конца, чтобы список не
    // останавливался под пальцем.
    CGFloat distanceToEnd = scrollView.contentSize.height
                          - scrollView.contentOffset.y
                          - scrollView.bounds.size.height;

    if (_hasMore && !_loading && _loadedOnce && distanceToEnd < scrollView.bounds.size.height) {
        [self loadMore];
    }
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (scrollView != _tableView || _refreshing || _loading) return;

    CGFloat top = _tableView.contentInset.top;
    CGFloat pulled = -(scrollView.contentOffset.y + top);

    if (pulled <= VKPullThreshold) return;

    _refreshing = YES;
    _pullLabel.text = @"Обновляем…";
    [_pullSpinner startAnimating];

    // Список остаётся оттянутым, пока идёт обновление: иначе он прыгает
    // обратно и кажется, что ничего не произошло.
    [UIView animateWithDuration:0.2 animations:^{
        _tableView.contentInset = UIEdgeInsetsMake(top + VKPullThreshold, 0, 0, 0);
    }];

    [self reload];
}

- (void)endRefreshing {
    if (!_refreshing) return;

    _refreshing = NO;
    [_pullSpinner stopAnimating];
    _pullLabel.text = @"Потяните, чтобы обновить";

    CGFloat top = [VKTheme topInsetForViewController:self] + [self additionalTopInset];

    [UIView animateWithDuration:0.25 animations:^{
        _tableView.contentInset = UIEdgeInsetsMake(top, 0, 0, 0);
    }];
}

#pragma mark - Таблица

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_items.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    // Наследник обязан переопределить. Пустая ячейка здесь — чтобы экран
    // с недописанным наследником открылся, а не снялся.
    static NSString *identifier = @"empty";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
    }
    return cell;
}

#pragma mark - Для наследников

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    if (completion) completion([NSArray array], NO, nil);
}

- (NSString *)emptyMessage {
    return @"Пусто";
}

- (CGFloat)additionalTopInset {
    return 0.0;
}

- (void)itemsDidChange {
}

#pragma mark - Повороты

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    return orientation != UIInterfaceOrientationPortraitUpsideDown
        || UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad;
}

// Высота ячеек считается от ширины таблицы, а она при повороте меняется —
// значит, пересчитать надо всё.
- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)orientation {
    [_tableView reloadData];
}

@end
