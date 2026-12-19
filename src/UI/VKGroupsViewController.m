//
//  VKGroupsViewController.m
//

#import "VKGroupsViewController.h"
#import "VKTabStrip.h"
#import "VKUserCell.h"
#import "VKUser.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKFormat.h"
#import "VKProfileViewController.h"

@implementation VKGroupsViewController {
    VKTabStrip *_tabs;
    BOOL _adminOnly;

    NSInteger _totalGroups;
    NSInteger _totalAdmin;
}

- (void)viewDidLoad {
    self.pageSize = 40;

    [super viewDidLoad];

    self.title = @"Сообщества";
    self.tableView.rowHeight = [VKUserCell height];

    _tabs = [[VKTabStrip alloc] initWithTitles:
             [NSArray arrayWithObjects:@"Сообщества", @"Управление", nil]];
    [self.view addSubview:_tabs];

    __weak VKGroupsViewController *weakSelf = self;

    _tabs.onSelect = ^(NSInteger index) {
        VKGroupsViewController *screen = weakSelf;
        if (screen == nil) return;

        [screen switchToAdminOnly:(index == 1)];
    };
}

- (void)switchToAdminOnly:(BOOL)adminOnly {
    _adminOnly = adminOnly;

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

- (void)itemsDidChange {
    NSMutableArray *titles = [NSMutableArray array];

    [titles addObject:_totalGroups > 0
        ? [NSString stringWithFormat:@"%@ %@", VKFormatCount(_totalGroups),
           VKPlural(_totalGroups, @"сообщество", @"сообщества", @"сообществ")]
        : @"Сообщества"];

    [titles addObject:_totalAdmin > 0
        ? [NSString stringWithFormat:@"Управление (%ld)", (long)_totalAdmin]
        : @"Управление"];

    [_tabs setTitles:titles];
}

#pragma mark - Данные

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:@"1" forKey:@"extended"];
    [params setObject:@"photo_100,members_count" forKey:@"fields"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)offset] forKey:@"offset"];

    if (_adminOnly) [params setObject:@"admin" forKey:@"filter"];

    [[VKApi shared] call:@"groups.get" params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        NSInteger total = VKJsonInteger(response, @"count");
        if (_adminOnly) {
            _totalAdmin = total;
        } else {
            _totalGroups = total;
        }

        NSArray *items = VKJsonArray(response, @"items");
        NSMutableArray *groups = [NSMutableArray array];

        for (NSUInteger i = 0; i < items.count; i++) {
            VKUser *group = [VKUser communityFromJson:VKJsonDictionaryAt(items, i)];
            if (group != nil) [groups addObject:group];
        }

        completion(groups, offset + (NSInteger)groups.count < total, nil);
    }];
}

- (NSString *)emptyMessage {
    return _adminOnly ? @"Вы ничем не управляете" : @"Сообществ нет";
}

#pragma mark - Таблица

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"group";

    VKUserCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKUserCell alloc] initWithStyle:UITableViewCellStyleDefault
                                  reuseIdentifier:identifier];
    }

    VKUser *group = [self.items objectAtIndex:indexPath.row];

    [cell fillWithUser:group detail:group.communityKind];
    [cell setPresenceIcon:nil];

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    VKUser *group = [self.items objectAtIndex:indexPath.row];

    VKProfileViewController *profile = [[VKProfileViewController alloc]
                                        initWithUserId:group.userId];
    [self.navigationController pushViewController:profile animated:YES];
}

@end
