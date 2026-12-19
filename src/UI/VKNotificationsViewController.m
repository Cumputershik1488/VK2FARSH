//
//  VKNotificationsViewController.m
//

#import "VKNotificationsViewController.h"
#import "VKNotification.h"
#import "VKUser.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKImageLoader.h"
#import "VKFormat.h"
#import "VKProfileViewController.h"
#import "VKLinkRouter.h"

static const CGFloat VKNotificationAvatar = 44.0;

@implementation VKNotificationsViewController {
    NSString *_nextFrom;
}

- (void)viewDidLoad {
    self.pageSize = 30;

    [super viewDidLoad];

    self.title = @"Ответы";
}

#pragma mark - Данные

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];

    // Как и лента, ответы листаются указателем, а не смещением: сверху
    // всё время добавляется новое, и смещение уехало бы вместе с ним.
    if (offset == 0) {
        _nextFrom = nil;
    } else if (_nextFrom.length > 0) {
        [params setObject:_nextFrom forKey:@"start_from"];
    }

    [[VKApi shared] call:@"notifications.get"
                  params:params
              completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        _nextFrom = VKJsonString(response, @"next_from");

        NSArray *items = [VKNotification notificationsFromResponse:response];
        completion(items, _nextFrom.length > 0, nil);
    }];
}

- (NSString *)emptyMessage {
    return @"Новых ответов нет";
}

#pragma mark - Таблица

- (NSString *)textForNotification:(VKNotification *)notification {
    // Фраза, пришедшая готовой, уже содержит имя: приписывать его второй
    // раз значит получить «Илья Илья оценил вашу запись».
    if (notification.author == nil) return notification.text;

    NSString *name = [notification.author displayName];
    if ([notification.text hasPrefix:name]) return notification.text;

    return [NSString stringWithFormat:@"%@ %@", name, notification.text];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    VKNotification *notification = [self.items objectAtIndex:indexPath.row];

    CGFloat inner = tableView.bounds.size.width - VKNotificationAvatar - 36.0;

    CGSize size = [[self textForNotification:notification] sizeWithFont:[VKTheme bodyFont]
                                                     constrainedToSize:CGSizeMake(inner, 200)
                                                         lineBreakMode:NSLineBreakByWordWrapping];

    CGFloat height = size.height + 34.0;
    if (notification.detail.length > 0) height += 18.0;

    return MAX(height, 64.0);
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"notification";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];

    UIImageView *avatar;
    UIImageView *badge;
    UILabel *text;
    UILabel *detail;
    UILabel *date;

    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
        cell.selectionStyle = UITableViewCellSelectionStyleGray;

        avatar = [[UIImageView alloc] initWithFrame:
                  CGRectMake(12, 10, VKNotificationAvatar, VKNotificationAvatar)];
        avatar.contentMode = UIViewContentModeScaleAspectFill;
        avatar.clipsToBounds = YES;
        avatar.layer.cornerRadius = VKNotificationAvatar / 2.0;
        avatar.tag = 1;
        [cell.contentView addSubview:avatar];

        // Значок в углу аватарки — по нему вид события виден, не читая текст.
        badge = [[UIImageView alloc] initWithFrame:
                 CGRectMake(12 + VKNotificationAvatar - 16,
                            10 + VKNotificationAvatar - 16, 18, 18)];
        badge.backgroundColor = [UIColor whiteColor];
        badge.layer.cornerRadius = 9.0;
        badge.contentMode = UIViewContentModeCenter;
        badge.clipsToBounds = YES;
        badge.tag = 2;
        [cell.contentView addSubview:badge];

        text = [[UILabel alloc] initWithFrame:CGRectZero];
        text.backgroundColor = [UIColor clearColor];
        text.font = [VKTheme bodyFont];
        text.textColor = [VKTheme primaryText];
        text.numberOfLines = 0;
        text.tag = 3;
        [cell.contentView addSubview:text];

        detail = [[UILabel alloc] initWithFrame:CGRectZero];
        detail.backgroundColor = [UIColor clearColor];
        detail.font = [VKTheme subtitleFont];
        detail.textColor = [VKTheme secondaryText];
        detail.tag = 4;
        [cell.contentView addSubview:detail];

        date = [[UILabel alloc] initWithFrame:CGRectZero];
        date.backgroundColor = [UIColor clearColor];
        date.font = [VKTheme smallFont];
        date.textColor = [VKTheme secondaryText];
        date.tag = 5;
        [cell.contentView addSubview:date];
    } else {
        avatar = (UIImageView *)[cell.contentView viewWithTag:1];
        badge = (UIImageView *)[cell.contentView viewWithTag:2];
        text = (UILabel *)[cell.contentView viewWithTag:3];
        detail = (UILabel *)[cell.contentView viewWithTag:4];
        date = (UILabel *)[cell.contentView viewWithTag:5];
    }

    VKNotification *notification = [self.items objectAtIndex:indexPath.row];

    CGFloat left = 12 + VKNotificationAvatar + 12;
    CGFloat inner = tableView.bounds.size.width - left - 12;

    NSString *line = [self textForNotification:notification];
    CGSize size = [line sizeWithFont:[VKTheme bodyFont]
                   constrainedToSize:CGSizeMake(inner, 200)
                       lineBreakMode:NSLineBreakByWordWrapping];

    text.text = line;
    text.frame = CGRectMake(left, 10, inner, size.height);

    CGFloat y = 10 + size.height + 2;

    detail.text = notification.detail;
    detail.frame = notification.detail.length > 0 ? CGRectMake(left, y, inner, 18) : CGRectZero;
    if (notification.detail.length > 0) y += 18;

    date.text = VKFormatAgo(notification.date);
    date.frame = CGRectMake(left, y, inner, 16);

    [VKImageLoader loadURL:notification.photoURL
                 intoImage:avatar
               placeholder:[VKTheme avatarPlaceholder]];

    if (notification.badge.length > 0) {
        NSString *icon = @"bell";
        UIColor *color = [VKTheme blue];

        if ([notification.badge isEqualToString:@"like"]) {
            icon = @"like";
            color = [UIColor colorWithRed:0.9 green:0.25 blue:0.25 alpha:1.0];
        } else if ([notification.badge isEqualToString:@"comment"]) {
            icon = @"comment";
        } else if ([notification.badge isEqualToString:@"repost"]) {
            icon = @"repost";
        } else if ([notification.badge isEqualToString:@"follow"]) {
            icon = @"plus";
        }

        badge.hidden = NO;
        badge.image = [VKIcons iconNamed:icon size:12.0 color:color];
    } else {
        badge.hidden = YES;
    }

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    VKNotification *notification = [self.items objectAtIndex:indexPath.row];

    /*
     * Новый вид сам говорит, куда вести (см. VKNotification.h).
     *
     * Раньше нажатие смотрело только на автора, а у нового вида автора
     * нет — это день рождения, подборка событий, новая запись, — и нажатие
     * не делало ничего. Своего экрана нет — браузер: пусть лучше откроется
     * страница, чем ничего.
     */
    if (notification.address.length > 0) {
        [VKLinkRouter open:notification.address from:self];
        return;
    }

    if (notification.author == nil) return;

    VKProfileViewController *profile = [[VKProfileViewController alloc]
                                        initWithUserId:notification.author.userId];
    [self.navigationController pushViewController:profile animated:YES];
}

@end
