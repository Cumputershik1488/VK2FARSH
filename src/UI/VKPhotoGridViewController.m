//
//  VKPhotoGridViewController.m
//
//  Сетка собирается вручную: UICollectionView появился в iOS 6, а нижняя
//  граница здесь 5.0. Каждая строка таблицы — три картинки рядом; ячейка
//  переиспользуется, как любая другая.
//

#import "VKPhotoGridViewController.h"
#import "VKAttachment.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKImageLoader.h"
#import "VKPhotoViewerController.h"

// Номер снимка держится прямо в картинке связанным объектом: ячейки
// переиспользуются, и по нажатию надо знать, какая из шестидесяти это была.
#include <objc/runtime.h>

static const NSInteger VKGridColumns = 3;
static const CGFloat VKGridGap = 2.0;

@implementation VKPhotoGridViewController {
    long long _ownerId;
    NSString *_albumId;
}

- (id)initWithOwnerId:(long long)ownerId albumId:(NSString *)albumId title:(NSString *)title {
    self = [super init];
    if (self) {
        _ownerId = ownerId;
        _albumId = [albumId copy];
        self.pageSize = 60;
        self.showsMenuButton = NO;   // сюда приходят вглубь, слева «назад»
        self.title = title;
    }
    return self;
}

/// Строки в духе iOS 6 здесь не общие: плитки снимков: строка с разделителем на них — лишняя полоса поперёк сетки.
- (BOOL)usesRowStyle {
    return NO;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = [UIColor whiteColor];
}

#pragma mark - Данные

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%lld", _ownerId] forKey:@"owner_id"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)offset] forKey:@"offset"];
    [params setObject:@"1" forKey:@"photo_sizes"];
    [params setObject:@"1" forKey:@"rev"];

    // Без album_id берём photos.getAll — это все снимки владельца подряд,
    // включая те, что лежат в системных альбомах.
    NSString *method = @"photos.getAll";

    if (_albumId.length > 0) {
        method = @"photos.get";
        [params setObject:_albumId forKey:@"album_id"];
    }

    [[VKApi shared] call:method params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        NSArray *items = VKJsonArray(response, @"items");
        NSMutableArray *photos = [NSMutableArray array];

        for (NSUInteger i = 0; i < items.count; i++) {
            NSDictionary *body = VKJsonDictionaryAt(items, i);
            if (body == nil) continue;

            NSDictionary *wrapper = [NSDictionary dictionaryWithObjectsAndKeys:
                                     @"photo", @"type", body, @"photo", nil];

            NSArray *parsed = [VKAttachment attachmentsFromJson:
                               [NSArray arrayWithObject:wrapper]];
            if (parsed.count > 0) [photos addObject:[parsed objectAtIndex:0]];
        }

        NSInteger total = VKJsonInteger(response, @"count");
        completion(photos, offset + (NSInteger)photos.count < total, nil);
    }];
}

- (NSString *)emptyMessage {
    return @"В альбоме пусто";
}

#pragma mark - Сетка

- (CGFloat)thumbSide {
    CGFloat width = self.tableView.bounds.size.width;
    return (width - VKGridGap * (VKGridColumns - 1)) / VKGridColumns;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return ((NSInteger)self.items.count + VKGridColumns - 1) / VKGridColumns;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self thumbSide] + VKGridGap;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"grid";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

        for (NSInteger i = 0; i < VKGridColumns; i++) {
            UIImageView *thumb = [[UIImageView alloc] initWithFrame:CGRectZero];
            thumb.contentMode = UIViewContentModeScaleAspectFill;
            thumb.clipsToBounds = YES;
            thumb.backgroundColor = [VKTheme pageBackground];
            thumb.userInteractionEnabled = YES;
            thumb.tag = 10 + i;

            UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                           initWithTarget:self action:@selector(thumbTapped:)];
            [thumb addGestureRecognizer:tap];

            [cell.contentView addSubview:thumb];
        }
    }

    CGFloat side = [self thumbSide];

    for (NSInteger i = 0; i < VKGridColumns; i++) {
        UIImageView *thumb = (UIImageView *)[cell.contentView viewWithTag:10 + i];

        NSInteger index = indexPath.row * VKGridColumns + i;

        thumb.frame = CGRectMake((side + VKGridGap) * i, 0, side, side);

        if (index >= (NSInteger)self.items.count) {
            // Последняя строка бывает неполной — лишние места просто
            // прячутся, а не заливаются серым.
            thumb.hidden = YES;
            thumb.image = nil;
            continue;
        }

        thumb.hidden = NO;

        // Номер снимка держим в самом виде: по нажатию надо знать, какой
        // именно открыть, а ячейки переиспользуются.
        objc_setAssociatedObject(thumb, @selector(thumbTapped:),
                                 [NSNumber numberWithInteger:index],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        VKAttachment *photo = [self.items objectAtIndex:(NSUInteger)index];

        // В сетку грузится маленький размер, а не тот, что показывается
        // на весь экран: иначе шестьдесят снимков по мегабайту каждый.
        [VKImageLoader loadURL:photo.previewURL intoImage:thumb placeholder:nil];
    }

    return cell;
}

- (void)thumbTapped:(UITapGestureRecognizer *)recognizer {
    NSNumber *index = objc_getAssociatedObject(recognizer.view, @selector(thumbTapped:));
    if (index == nil) return;

    VKPhotoViewerController *viewer = [[VKPhotoViewerController alloc]
                                       initWithAttachments:self.items
                                                startIndex:[index integerValue]];
    [self presentModalViewController:viewer animated:YES];
}

@end
