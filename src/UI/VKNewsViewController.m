//
//  VKNewsViewController.m
//

#import "VKNewsViewController.h"
#import "VKPostCell.h"
#import "VKPost.h"
#import "VKUser.h"
#import "VKAttachment.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKPhotoViewerController.h"
#import "VKProfileViewController.h"
#import "VKVideoPlayer.h"
#import "VKAttachmentOpener.h"
#import "VKAudioPlayer.h"
#import "VKLinkRouter.h"
#import "VKPostPageViewController.h"

@implementation VKNewsViewController {
    /// Лента листается не смещением, а указателем на следующую страницу:
    /// пока читаешь, сверху появляются новые записи, и смещение уехало бы
    /// вместе с ними — часть записей пришла бы дважды, часть пропала бы.
    NSString *_nextFrom;

    /// Развёрнутые записи — по паре «владелец_номер». Хранить сам объект
    /// нельзя: при обновлении списка приходят другие экземпляры тех же
    /// записей, и разворот бы слетал.
    NSMutableSet *_expanded;
}

/// Строки в духе iOS 6 здесь не общие: карточки записей оформляет сама ячейка (VKPostCell).
- (BOOL)usesRowStyle {
    return NO;
}

- (void)viewDidLoad {
    self.pageSize = 20;

    [super viewDidLoad];

    self.title = @"Новости";
    _expanded = [NSMutableSet set];

    self.tableView.backgroundColor = [VKTheme feedBackground];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
}

- (NSString *)keyForPost:(VKPost *)post {
    return [NSString stringWithFormat:@"%lld_%lld", post.ownerId, post.postId];
}

#pragma mark - Данные

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:@"post" forKey:@"filters"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];

    if (offset == 0) {
        _nextFrom = nil;
    } else if (_nextFrom.length > 0) {
        [params setObject:_nextFrom forKey:@"start_from"];
    }

    [[VKApi shared] call:@"newsfeed.get" params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        _nextFrom = VKJsonString(response, @"next_from");

        NSArray *posts = [VKPost postsFromResponse:response];

#ifdef VK2U_DEBUG
        // Сколько записей прислали и сколько из них удалось разобрать.
        // Расхождение здесь — это уже наша беда, а не сервера, и по одному
        // «в ленте пока пусто» их не различить.
        NSLog(@"[VK2U/лента] прислано %lu, разобрано %lu, дальше %@",
              (unsigned long)VKJsonArray(response, @"items").count,
              (unsigned long)posts.count,
              _nextFrom.length > 0 ? _nextFrom : @"некуда");
#endif

        completion(posts, _nextFrom.length > 0, nil);
    }];
}

- (NSString *)emptyMessage {
    return @"В ленте пока пусто";
}

#pragma mark - Таблица

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    VKPost *post = [self.items objectAtIndex:indexPath.row];

    return [VKPostCell heightForPost:post
                               width:tableView.bounds.size.width
                            expanded:[_expanded containsObject:[self keyForPost:post]]];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"post";

    VKPostCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKPostCell alloc] initWithStyle:UITableViewCellStyleDefault
                                  reuseIdentifier:identifier];
    }

    VKPost *post = [self.items objectAtIndex:indexPath.row];
    NSString *key = [self keyForPost:post];

    [cell fillWithPost:post expanded:[_expanded containsObject:key]];

    cell.onExpand = ^{
        [_expanded addObject:key];

        // Перезагружаем одну строку, а не всю таблицу: список длинный,
        // и полная перезагрузка сбросила бы прокрутку.
        [tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:indexPath]
                          withRowAnimation:UITableViewRowAnimationNone];
    };

    cell.onAuthor = ^{
        VKProfileViewController *profile = [[VKProfileViewController alloc]
                                            initWithUserId:post.ownerId];
        [self.navigationController pushViewController:profile animated:YES];
    };

    // Ссылка на запись, человека или сообщество открывается своим экраном,
    // прочее — браузером (см. VKLinkRouter.h).
    // Комментарии — страницей записи, сразу на них.
    cell.onComments = ^{
        VKPostPageViewController *page = [[VKPostPageViewController alloc] initWithPost:post];
        page.startsAtComments = YES;
        [self.navigationController pushViewController:page animated:YES];
    };

    cell.onLink = ^(NSString *address) {
        [VKLinkRouter open:address from:self];
    };

    cell.onAttachment = ^(VKAttachment *attachment) {
        [self openAttachment:attachment fromPost:post];
    };

    cell.onPhoto = ^(NSInteger index) {
        [self openMediaOfPost:post];
    };

    cell.onLike = ^{
        [self toggleLikeOnPost:post atIndexPath:indexPath];
    };

    return cell;
}

#pragma mark - Действия

/// Нажали на крупную картинку записи. Открывается то же, что нарисовано:
/// снимок — просмотрщиком, кадр видео — проигрывателем, обложка статьи —
/// самой статьёй. Раньше здесь искались только фотографии и видео,
/// и нажатие на статью или товар не делало ничего.
- (void)openMediaOfPost:(VKPost *)post {
    NSArray *attachments = post.attachments.count > 0 ? post.attachments : post.repostAttachments;

    for (NSUInteger i = 0; i < attachments.count; i++) {
        VKAttachment *attachment = [attachments objectAtIndex:i];

        if ([attachment showsAsPicture]) {
            [VKAttachmentOpener open:attachment neighbours:attachments from:self];
            return;
        }
    }

    NSMutableArray *photos = [NSMutableArray array];
    VKAttachment *video = nil;

    for (NSUInteger i = 0; i < attachments.count; i++) {
        VKAttachment *attachment = [attachments objectAtIndex:i];
        if (attachment.type == VKAttachmentTypePhoto) [photos addObject:attachment];
        if (attachment.type == VKAttachmentTypeVideo && video == nil) video = attachment;
    }

    if (photos.count > 0) {
        VKPhotoViewerController *viewer = [[VKPhotoViewerController alloc]
                                           initWithAttachments:photos startIndex:0];
        [self presentModalViewController:viewer animated:YES];
        return;
    }

    if (video != nil) [VKVideoPlayer playAttachment:video from:self];
}

/// Нажали на вложение в записи. Что с ним делать, решает один
/// на всё приложение VKAttachmentOpener: у ленты, страницы и переписки
/// правила одни и те же.
- (void)openAttachment:(VKAttachment *)attachment fromPost:(VKPost *)post {
    NSArray *neighbours = post.attachments.count > 0
        ? post.attachments : post.repostAttachments;

    [VKAttachmentOpener open:attachment neighbours:neighbours from:self];
}

- (void)toggleLikeOnPost:(VKPost *)post atIndexPath:(NSIndexPath *)indexPath {
    BOOL liked = post.liked;

    // Отметка ставится сразу, не дожидаясь сервера: ждать полсекунды после
    // нажатия на сердечко невыносимо. Если сервер откажет — вернём как было.
    post.liked = !liked;
    post.likes += liked ? -1 : 1;

    [self.tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:indexPath]
                          withRowAnimation:UITableViewRowAnimationNone];

    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:@"post" forKey:@"type"];
    [params setObject:[NSString stringWithFormat:@"%lld", post.ownerId] forKey:@"owner_id"];
    [params setObject:[NSString stringWithFormat:@"%lld", post.postId] forKey:@"item_id"];

    [[VKApi shared] call:(liked ? @"likes.delete" : @"likes.add")
                  params:params
              completion:^(id response, NSError *error) {
        if (error == nil) {
            // Сервер вернул точное число — оно вернее нашего подсчёта.
            NSInteger exact = VKJsonInteger(response, @"likes");
            if (exact > 0) post.likes = exact;
        } else {
            post.liked = liked;
            post.likes += liked ? 1 : -1;
        }

        [self.tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:indexPath]
                              withRowAnimation:UITableViewRowAnimationNone];
    }];
}

@end
