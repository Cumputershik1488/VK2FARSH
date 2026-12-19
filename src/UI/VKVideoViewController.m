//
//  VKVideoViewController.m
//

#import "VKVideoViewController.h"
#import "VKAttachment.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKFormat.h"
#import "VKImageLoader.h"
#import "VKVideoPlayer.h"
#import "VKSearchField.h"
#import "VKVideoCatalogViewController.h"

static const CGFloat VKVideoRowHeight = 86.0;
static const CGFloat VKVideoThumbWidth = 120.0;

@implementation VKVideoViewController {
    long long _ownerId;
    long long _albumId;
    NSString *_albumTitle;

    VKSearchField *_search;
    NSString *_query;
}

- (id)initWithOwnerId:(long long)ownerId {
    self = [super init];
    if (self) {
        _ownerId = ownerId;
        self.pageSize = 30;
    }
    return self;
}

- (id)initWithOwnerId:(long long)ownerId albumId:(long long)albumId title:(NSString *)title {
    self = [self initWithOwnerId:ownerId];
    if (self) {
        _albumId = albumId;
        _albumTitle = [title copy];
        self.showsMenuButton = NO;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = _albumTitle.length > 0 ? _albumTitle : @"Видео";
    self.tableView.rowHeight = VKVideoRowHeight;

    if (_albumId == 0) {
        _search = [[VKSearchField alloc] initWithFrame:
                   CGRectMake(0, 0, self.view.bounds.size.width, [VKSearchField height])];

        __weak VKVideoViewController *searching = self;
        _search.onQuery = ^(NSString *query) { [searching searchFor:query]; };

        self.tableView.tableHeaderView = _search;
    }

    // Каталог ВКонтакте — отдельным экраном по кнопке справа: там своя
    // разбивка на разделы, и мешать её со списком своих записей незачем.
    if (_albumId == 0) {
        self.navigationItem.rightBarButtonItem =
            [[UIBarButtonItem alloc] initWithTitle:@"Каталог"
                                             style:UIBarButtonItemStyleBordered
                                            target:self
                                            action:@selector(openCatalog)];
    }
}

#pragma mark - Поиск и каталог

- (void)searchFor:(NSString *)query {
    NSString *clean = [query stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if ([clean isEqualToString:_query] || (clean.length == 0 && _query.length == 0)) return;

    _query = clean.length > 0 ? clean : nil;
    [self reload];
}

- (void)openCatalog {
    VKVideoCatalogViewController *catalog = [[VKVideoCatalogViewController alloc] init];
    catalog.showsMenuButton = NO;

    [self.navigationController pushViewController:catalog animated:YES];
}

#pragma mark - Данные

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)offset] forKey:@"offset"];
    [params setObject:@"1" forKey:@"extended"];

    NSString *method = @"video.get";

    if (_query.length > 0) {
        method = @"video.search";
        [params setObject:_query forKey:@"q"];

        // Порядок «по релевантности» и без ограничения по длине: иначе
        // сервер отдаёт свежие ролики вместо подходящих.
        [params setObject:@"0" forKey:@"sort"];
        [params setObject:@"1" forKey:@"adult"];
    } else {
        [params setObject:[NSString stringWithFormat:@"%lld", _ownerId] forKey:@"owner_id"];

        if (_albumId != 0) {
            [params setObject:[NSString stringWithFormat:@"%lld", _albumId] forKey:@"album_id"];
        }
    }

    [[VKApi shared] call:method params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        NSArray *items = VKJsonArray(response, @"items");
        NSMutableArray *videos = [NSMutableArray array];

        for (NSUInteger i = 0; i < items.count; i++) {
            NSDictionary *body = VKJsonDictionaryAt(items, i);
            if (body == nil) continue;

            NSDictionary *wrapper = [NSDictionary dictionaryWithObjectsAndKeys:
                                     @"video", @"type", body, @"video", nil];

            NSArray *parsed = [VKAttachment attachmentsFromJson:
                               [NSArray arrayWithObject:wrapper]];
            if (parsed.count == 0) continue;

            VKAttachment *video = [parsed objectAtIndex:0];

            // Под названием показываем число просмотров — как в самом
            // ВКонтакте; длительность уходит на картинку.
            NSInteger views = VKJsonInteger(body, @"views");
            video.subtitle = views > 0
                ? [NSString stringWithFormat:@"%@ %@", VKFormatCount(views),
                   VKPlural(views, @"просмотр", @"просмотра", @"просмотров")]
                : @"Нет просмотров";

            [videos addObject:video];
        }

        NSInteger total = VKJsonInteger(response, @"count");
        completion(videos, offset + (NSInteger)videos.count < total, nil);
    }];
}

- (NSString *)emptyMessage {
    if (_query.length > 0) return @"Ничего не нашлось";
    return @"Видеозаписей нет";
}

#pragma mark - Таблица

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"video";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];

    UIImageView *thumb;
    UILabel *duration;
    UILabel *title;
    UILabel *subtitle;

    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];

        thumb = [[UIImageView alloc] initWithFrame:CGRectMake(12, 10, VKVideoThumbWidth, 68)];
        thumb.contentMode = UIViewContentModeScaleAspectFill;
        thumb.clipsToBounds = YES;
        thumb.backgroundColor = [VKTheme pageBackground];
        thumb.tag = 1;
        [cell.contentView addSubview:thumb];

        duration = [[UILabel alloc] initWithFrame:CGRectMake(12 + VKVideoThumbWidth - 46, 58, 42, 16)];
        duration.font = [UIFont boldSystemFontOfSize:11.0];
        duration.textColor = [UIColor whiteColor];
        duration.textAlignment = NSTextAlignmentCenter;
        duration.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.6];
        duration.tag = 2;
        [cell.contentView addSubview:duration];

        title = [[UILabel alloc] initWithFrame:CGRectZero];
        title.backgroundColor = [UIColor clearColor];
        title.font = [UIFont systemFontOfSize:15.0];
        title.textColor = [VKTheme primaryText];
        title.numberOfLines = 2;
        title.tag = 3;
        [cell.contentView addSubview:title];

        subtitle = [[UILabel alloc] initWithFrame:CGRectZero];
        subtitle.backgroundColor = [UIColor clearColor];
        subtitle.font = [VKTheme subtitleFont];
        subtitle.textColor = [VKTheme secondaryText];
        subtitle.tag = 4;
        [cell.contentView addSubview:subtitle];
    } else {
        thumb = (UIImageView *)[cell.contentView viewWithTag:1];
        duration = (UILabel *)[cell.contentView viewWithTag:2];
        title = (UILabel *)[cell.contentView viewWithTag:3];
        subtitle = (UILabel *)[cell.contentView viewWithTag:4];
    }

    VKAttachment *video = [self.items objectAtIndex:indexPath.row];

    CGFloat left = 12 + VKVideoThumbWidth + 12;
    CGFloat inner = tableView.bounds.size.width - left - 12;

    title.frame = CGRectMake(left, 12, inner, 40);
    subtitle.frame = CGRectMake(left, 54, inner, 18);

    title.text = video.title;
    subtitle.text = video.subtitle;
    duration.text = VKFormatDuration(video.duration);

    [VKImageLoader loadURL:video.previewURL intoImage:thumb placeholder:nil];

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    VKAttachment *video = [self.items objectAtIndex:indexPath.row];
    [VKVideoPlayer playAttachment:video from:self];
}

@end
