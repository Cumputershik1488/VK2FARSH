//
//  VKPhotosViewController.m
//

#import "VKPhotosViewController.h"
#import "VKPhotoGridViewController.h"
#import "VKAlbum.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKImageLoader.h"
#import "VKSession.h"

static const CGFloat VKAlbumRowHeight = 84.0;
static const CGFloat VKAlbumCover = 64.0;

@implementation VKPhotosViewController {
    long long _ownerId;
}

- (id)initWithOwnerId:(long long)ownerId {
    self = [super init];
    if (self) {
        _ownerId = ownerId;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Фотографии";
    self.tableView.rowHeight = VKAlbumRowHeight;
}

#pragma mark - Данные

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    // Альбомов у человека единицы, страницами их не берут: один запрос
    // и всё. Подгрузка снизу здесь просто не понадобится.
    if (offset > 0) {
        completion([NSArray array], NO, nil);
        return;
    }

    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%lld", _ownerId] forKey:@"owner_id"];
    [params setObject:@"1" forKey:@"need_covers"];
    [params setObject:@"1" forKey:@"need_system"];
    [params setObject:@"1" forKey:@"photo_sizes"];

    [[VKApi shared] call:@"photos.getAlbums" params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        NSArray *items = VKJsonArray(response, @"items");
        NSMutableArray *albums = [NSMutableArray array];

        // Первым идёт не альбом, а «Все фотографии»: во ВКонтакте снимки
        // со стены и из переписки лежат в системных альбомах, и человек
        // ищет их именно так.
        VKAlbum *all = [[VKAlbum alloc] init];
        all.albumId = 0;
        all.ownerId = _ownerId;
        all.title = @"Все фотографии";
        [albums addObject:all];

        for (NSUInteger i = 0; i < items.count; i++) {
            VKAlbum *album = [VKAlbum albumFromJson:VKJsonDictionaryAt(items, i)];
            if (album == nil) continue;

            if (all.thumb == nil) all.thumb = album.thumb;
            [albums addObject:album];
        }

        completion(albums, NO, nil);
    }];
}

- (NSString *)emptyMessage {
    return @"Фотографий нет";
}

#pragma mark - Таблица

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"album";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];

    UIImageView *cover;
    UILabel *title;
    UILabel *count;

    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

        cover = [[UIImageView alloc] initWithFrame:CGRectMake(12, 10, VKAlbumCover, VKAlbumCover)];
        cover.contentMode = UIViewContentModeScaleAspectFill;
        cover.clipsToBounds = YES;
        cover.backgroundColor = [VKTheme pageBackground];
        cover.tag = 1;
        [cell.contentView addSubview:cover];

        title = [[UILabel alloc] initWithFrame:CGRectZero];
        title.font = [UIFont systemFontOfSize:16.0];
        title.textColor = [VKTheme primaryText];
        title.tag = 2;
        [cell.contentView addSubview:title];

        count = [[UILabel alloc] initWithFrame:CGRectZero];
        count.font = [VKTheme subtitleFont];
        count.textColor = [VKTheme secondaryText];
        count.tag = 3;
        [cell.contentView addSubview:count];
    } else {
        cover = (UIImageView *)[cell.contentView viewWithTag:1];
        title = (UILabel *)[cell.contentView viewWithTag:2];
        count = (UILabel *)[cell.contentView viewWithTag:3];
    }

    VKAlbum *album = [self.items objectAtIndex:indexPath.row];

    CGFloat left = 12 + VKAlbumCover + 12;
    CGFloat inner = tableView.bounds.size.width - left - 40;

    title.frame = CGRectMake(left, 22, inner, 20);
    count.frame = CGRectMake(left, 44, inner, 18);

    title.text = album.title;
    count.text = album.size > 0 ? [album sizeText] : @"";

    [VKImageLoader loadURL:album.thumb intoImage:cover placeholder:nil];

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    VKAlbum *album = [self.items objectAtIndex:indexPath.row];

    // Системные альбомы ходят под отрицательными номерами: −6 — аватарки,
    // −7 — со стены, −15 — сохранённые. Ноль означает «все сразу».
    NSString *albumId = album.albumId == 0
        ? nil : [NSString stringWithFormat:@"%lld", album.albumId];

    VKPhotoGridViewController *grid = [[VKPhotoGridViewController alloc]
                                       initWithOwnerId:_ownerId
                                               albumId:albumId
                                                 title:album.title];

    [self.navigationController pushViewController:grid animated:YES];
}

@end
