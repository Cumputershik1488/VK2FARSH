//
//  VKFriendsViewController.m
//

#import "VKFriendsViewController.h"
#import "VKTabStrip.h"
#import "VKUserCell.h"
#import "VKUser.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKFormat.h"
#import "VKProfileViewController.h"
#import "VKChatViewController.h"

typedef NS_ENUM(NSInteger, VKFriendsTab) {
    VKFriendsTabAll = 0,
    VKFriendsTabOnline,
    VKFriendsTabRequests
};

@implementation VKFriendsViewController {
    VKTabStrip *_tabs;
    VKFriendsTab _tab;

    NSInteger _totalFriends;
    NSInteger _totalOnline;
    NSInteger _totalRequests;

    /// Номера друзей в сети. friends.getOnline отдаёт только их, без имён,
    /// поэтому список запоминается целиком, а имена подтягиваются страницами
    /// через users.get — иначе на полутора тысячах друзей пришлось бы
    /// выкачать весь список, чтобы показать сорок человек.
    NSArray *_onlineIds;
}

- (void)viewDidLoad {
    self.pageSize = 40;

    [super viewDidLoad];

    self.title = @"Друзья";
    self.tableView.rowHeight = [VKUserCell height];

    _tabs = [[VKTabStrip alloc] initWithTitles:
             [NSArray arrayWithObjects:@"Друзья", @"В сети", @"Заявки", nil]];
    [self.view addSubview:_tabs];

    __weak VKFriendsViewController *weakSelf = self;

    _tabs.onSelect = ^(NSInteger index) {
        VKFriendsViewController *screen = weakSelf;
        if (screen == nil) return;

        [screen switchToTab:(VKFriendsTab)index];
    };
}

/// Переключение вкладки: список очищается сразу, чтобы на экране не осталось
/// чужих строк, пока идёт запрос.
- (void)switchToTab:(VKFriendsTab)tab {
    _tab = tab;
    _onlineIds = nil;

    [self.items removeAllObjects];
    [self.tableView reloadData];
    [self reload];
}

- (CGFloat)additionalTopInset {
    return [VKTabStrip height];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    CGFloat top = [VKTheme topInsetForViewController:self];
    _tabs.frame = CGRectMake(0, top, self.view.bounds.size.width, [VKTabStrip height]);
}

/// Числа в названиях вкладок приходят вместе со списками, поэтому названия
/// переписываются после каждой загрузки.
- (void)updateTabTitles {
    NSMutableArray *titles = [NSMutableArray array];

    [titles addObject:_totalFriends > 0
        ? [NSString stringWithFormat:@"%@ %@", VKFormatCount(_totalFriends),
           VKPlural(_totalFriends, @"друг", @"друга", @"друзей")]
        : @"Друзья"];

    [titles addObject:_totalOnline > 0
        ? [NSString stringWithFormat:@"%ld в сети", (long)_totalOnline] : @"В сети"];

    [titles addObject:_totalRequests > 0
        ? [NSString stringWithFormat:@"%ld %@", (long)_totalRequests,
           VKPlural(_totalRequests, @"заявка", @"заявки", @"заявок")]
        : @"Заявки"];

    [_tabs setTitles:titles];
}

- (void)itemsDidChange {
    [self updateTabTitles];
}

#pragma mark - Данные

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    switch (_tab) {
        case VKFriendsTabAll:      [self fetchAllFromOffset:offset completion:completion]; break;
        case VKFriendsTabOnline:   [self fetchOnlineFromOffset:offset completion:completion]; break;
        case VKFriendsTabRequests: [self fetchRequestsFromOffset:offset completion:completion]; break;
    }
}

- (void)fetchAllFromOffset:(NSInteger)offset
                completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:@"photo_100,online,online_app,last_seen,sex,city" forKey:@"fields"];
    [params setObject:@"hints" forKey:@"order"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)offset] forKey:@"offset"];

    [[VKApi shared] call:@"friends.get" params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        _totalFriends = VKJsonInteger(response, @"count");

        NSArray *items = VKJsonArray(response, @"items");
        NSMutableArray *users = [NSMutableArray array];

        for (NSUInteger i = 0; i < items.count; i++) {
            VKUser *user = [VKUser userFromJson:VKJsonDictionaryAt(items, i)];
            if (user != nil) [users addObject:user];
        }

        completion(users, offset + (NSInteger)users.count < _totalFriends, nil);
    }];
}

- (void)fetchOnlineFromOffset:(NSInteger)offset
                   completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    if (_onlineIds != nil) {
        [self fetchNamesForOnlineFromOffset:offset completion:completion];
        return;
    }

    NSDictionary *params = [NSDictionary dictionaryWithObject:@"1" forKey:@"online_mobile"];

    [[VKApi shared] call:@"friends.getOnline" params:params completion:^(id response, NSError *error) {
        // При online_mobile=1 ответ — словарь с двумя списками: за столом
        // и с телефона. Без него это просто массив номеров.
        if ([response isKindOfClass:[NSDictionary class]]) {
            NSMutableArray *merged = [NSMutableArray array];

            NSArray *desktop = VKJsonArray(response, @"online");
            NSArray *mobile = VKJsonArray(response, @"online_mobile");

            if (desktop.count > 0) [merged addObjectsFromArray:desktop];
            if (mobile.count > 0) [merged addObjectsFromArray:mobile];

            _onlineIds = merged;
        } else if ([response isKindOfClass:[NSArray class]]) {
            _onlineIds = response;
        } else {
            completion(nil, NO, error);
            return;
        }

        _totalOnline = (NSInteger)_onlineIds.count;

        [self fetchNamesForOnlineFromOffset:offset completion:completion];
    }];
}

- (void)fetchNamesForOnlineFromOffset:(NSInteger)offset
                           completion:(void (^)(NSArray *, BOOL, NSError *))completion {
    if (offset >= (NSInteger)_onlineIds.count) {
        completion([NSArray array], NO, nil);
        return;
    }

    NSRange range = NSMakeRange((NSUInteger)offset,
                                MIN((NSUInteger)self.pageSize,
                                    _onlineIds.count - (NSUInteger)offset));

    NSArray *slice = [_onlineIds subarrayWithRange:range];

    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[slice componentsJoinedByString:@","] forKey:@"user_ids"];
    [params setObject:@"photo_100,online,online_app,last_seen,sex" forKey:@"fields"];

    [[VKApi shared] call:@"users.get" params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSArray class]]) {
            completion(nil, NO, error);
            return;
        }

        NSMutableArray *users = [NSMutableArray array];

        for (NSUInteger i = 0; i < [response count]; i++) {
            VKUser *user = [VKUser userFromJson:VKJsonDictionaryAt(response, i)];
            if (user != nil) [users addObject:user];
        }

        completion(users, NSMaxRange(range) < _onlineIds.count, nil);
    }];
}

- (void)fetchRequestsFromOffset:(NSInteger)offset
                     completion:(void (^)(NSArray *, BOOL, NSError *))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:@"1" forKey:@"extended"];
    [params setObject:@"1" forKey:@"need_viewed"];
    [params setObject:@"photo_100,online,sex,city" forKey:@"fields"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)offset] forKey:@"offset"];

    [[VKApi shared] call:@"friends.getRequests" params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        _totalRequests = VKJsonInteger(response, @"count");

        NSArray *items = VKJsonArray(response, @"items");
        NSMutableArray *users = [NSMutableArray array];

        for (NSUInteger i = 0; i < items.count; i++) {
            NSDictionary *item = VKJsonDictionaryAt(items, i);

            // При extended=1 человек лежит прямо в элементе, при обычном —
            // в поле user_id, и тогда имени в ответе нет вовсе.
            VKUser *user = [VKUser userFromJson:item];
            if (user != nil && user.userId != 0) [users addObject:user];
        }

        completion(users, offset + (NSInteger)users.count < _totalRequests, nil);
    }];
}

- (NSString *)emptyMessage {
    switch (_tab) {
        case VKFriendsTabOnline:   return @"Сейчас никого нет в сети";
        case VKFriendsTabRequests: return @"Заявок нет";
        default:                   return @"Друзей пока нет";
    }
}

#pragma mark - Таблица

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"user";

    VKUserCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKUserCell alloc] initWithStyle:UITableViewCellStyleDefault
                                  reuseIdentifier:identifier];
    }

    VKUser *user = [self.items objectAtIndex:indexPath.row];

    // В общем списке под именем город, в списке «в сети» — ничего: там
    // важнее значок платформы справа.
    NSString *detail = (_tab == VKFriendsTabAll) ? user.city : nil;
    if (_tab == VKFriendsTabRequests) detail = @"хочет добавиться в друзья";

    [cell fillWithUser:user detail:detail];

    if (user.online) {
        NSString *icon = @"dot";

        if (user.onlineApp == 2274003) icon = @"android";
        else if (user.onlineApp == 3140623 || user.onlineApp == 3682744
                 || user.onlineApp == 6146827) icon = @"apple";

        [cell setPresenceIcon:icon];
    } else {
        [cell setPresenceIcon:nil];
    }

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    VKUser *user = [self.items objectAtIndex:indexPath.row];

    VKProfileViewController *profile = [[VKProfileViewController alloc]
                                        initWithUserId:user.userId];
    [self.navigationController pushViewController:profile animated:YES];
}

@end
