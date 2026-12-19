//
//  VKAttachmentOpener.m
//

#import "VKAttachmentOpener.h"
#import "VKAttachment.h"
#import "VKAudioPlayer.h"
#import "VKVideoPlayer.h"
#import "VKPostPageViewController.h"
#import "VKPhotoGridViewController.h"
#import "VKPhotoViewerController.h"
#import "VKQuickLook.h"
#import "VKMediaCache.h"
#import "VKDownloader.h"
#import "VKLinkRouter.h"

@implementation VKAttachmentOpener

/**
 * Адрес страницы ВКонтакте для вложения.
 *
 * У части видов он приходит готовым (`url` у ссылки, статьи, заметки),
 * у остальных его нужно собрать из номеров: страницы вида
 * vk.com/wall-1_2, vk.com/market-1_2, vk.com/music/playlist/-1_2.
 * Это те же адреса, что открывает сам ВКонтакте, и в браузере на них
 * человека встретит знакомая страница, а не ошибка.
 */
+ (NSString *)webAddressFor:(VKAttachment *)attachment {
    if (attachment.url.length > 0) return attachment.url;

    NSString *prefix = nil;

    switch (attachment.type) {
        case VKAttachmentTypeWall:        prefix = @"wall"; break;
        case VKAttachmentTypeMarket:      prefix = @"market"; break;
        case VKAttachmentTypeMarketAlbum: prefix = @"market_album"; break;
        case VKAttachmentTypeAlbum:       prefix = @"album"; break;
        case VKAttachmentTypePage:        prefix = @"page"; break;
        case VKAttachmentTypeNote:        prefix = @"note"; break;
        case VKAttachmentTypeStory:       prefix = @"story"; break;
        case VKAttachmentTypeNarrative:   prefix = @"narrative"; break;
        case VKAttachmentTypeEvent:       prefix = @"event"; break;
        case VKAttachmentTypeVideo:       prefix = @"video"; break;
        case VKAttachmentTypePoll:        prefix = @"poll"; break;

        case VKAttachmentTypePlaylist:
            // У подборки адрес устроен иначе: раздел music и номер через
            // подчёркивание.
            if (attachment.ownerId == 0 || attachment.itemId == 0) return nil;

            return [NSString stringWithFormat:@"https://vk.com/music/playlist/%lld_%lld",
                    attachment.ownerId, attachment.itemId];

        default:
            /*
             * У ссылки, статьи, кнопки под записью и прочего своего
             * номера нет — зато есть готовый адрес, и открывать надо
             * именно его. Раньше здесь возвращался nil, и нажатие
             * по ссылке-вложению не делало ровно ничего: в журнале
             * оставалось «открывать нечем», а на экране — тишина.
             */
            return [attachment.url hasPrefix:@"http"] ? attachment.url : nil;
    }

    if (attachment.ownerId == 0 || attachment.itemId == 0) {
        // Номера нет, но адрес бывает и здесь — например, у записи,
        // пришедшей без владельца.
        return [attachment.url hasPrefix:@"http"] ? attachment.url : nil;
    }

    NSString *address = [NSString stringWithFormat:@"https://vk.com/%@%lld_%lld",
                         prefix, attachment.ownerId, attachment.itemId];

    // Ключ доступа нужен там, где запись закрыта от посторонних: без него
    // страница ответит «доступ запрещён» даже своему автору.
    if (attachment.accessKey.length > 0) {
        address = [address stringByAppendingFormat:@"_%@", attachment.accessKey];
    }

    return address;
}

+ (void)open:(VKAttachment *)attachment
  neighbours:(NSArray *)neighbours
        from:(UIViewController *)controller {
    if (attachment == nil) return;

    switch (attachment.type) {
        case VKAttachmentTypePhoto:
        case VKAttachmentTypeGraffiti:
        case VKAttachmentTypeSticker:
            [self showPicture:attachment neighbours:neighbours from:controller];
            return;

        case VKAttachmentTypeAudio:
        case VKAttachmentTypePodcast:
        case VKAttachmentTypeAudioMessage: {
            // Очередь — соседние записи того же сообщения: по концу песни
            // плеер возьмёт следующую, а не остановится.
            NSMutableArray *tracks = [NSMutableArray array];

            for (NSUInteger i = 0; i < neighbours.count; i++) {
                VKAttachment *item = [neighbours objectAtIndex:i];

                if (item.type == VKAttachmentTypeAudio
                    || item.type == VKAttachmentTypePodcast) {
                    [tracks addObject:item];
                }
            }

            if (tracks.count > 0) [[VKAudioPlayer shared] setQueue:tracks];
            [[VKAudioPlayer shared] playAttachment:attachment];
            return;
        }

        case VKAttachmentTypeVideo:
        case VKAttachmentTypeVideoMessage:
            [VKVideoPlayer playAttachment:attachment from:controller];
            return;

        // Пересланная запись открывается своей страницей: браузер здесь
        // означал бы выход из приложения на страницу, которую старый
        // Safari к тому же толком не покажет.
        case VKAttachmentTypeWall: {
            VKPostPageViewController *page =
                [[VKPostPageViewController alloc] initWithAttachment:attachment];

            [controller.navigationController pushViewController:page animated:YES];
            return;
        }

        // Фотоальбом — своей сеткой: она у нас уже есть, и снимки в ней
        // открываются просмотрщиком, а не страницей сайта.
        case VKAttachmentTypeAlbum: {
            if (attachment.ownerId == 0 || attachment.itemId == 0) break;

            VKPhotoGridViewController *grid = [[VKPhotoGridViewController alloc]
                initWithOwnerId:attachment.ownerId
                        albumId:[NSString stringWithFormat:@"%lld", attachment.itemId]
                          title:(attachment.title.length > 0 ? attachment.title : @"Альбом")];

            [controller.navigationController pushViewController:grid animated:YES];
            return;
        }

        case VKAttachmentTypeDocument:
            // Картинку-документ (снимок экрана, gif) показываем сами,
            // остальное — системным просмотрщиком, скачав к себе.
            if (attachment.previewURL.length > 0) {
                [self showPicture:attachment neighbours:nil from:controller];
                return;
            }

            [self openDocument:attachment from:controller completion:NULL];
            return;

        default:
            break;
    }

    NSString *address = [self webAddressFor:attachment];

    if (address.length == 0) {
        NSLog(@"[VK2U] вложение «%@» открывать нечем", [attachment summary]);
        return;
    }

    // Вложение-ссылка часто ведёт на саму ВКонтакте — на запись или
    // сообщество. Такое открывается своим экраном: браузер на iOS 5
    // с нынешним vk.ru и не договорится (см. VKLinkRouter.h).
    [VKLinkRouter open:address from:controller];
}

+ (void)openDocument:(VKAttachment *)document
                from:(UIViewController *)controller
          completion:(void (^)(void))completion {

    NSString *path = [VKMediaCache pathForKind:VKMediaKindDocument attachment:document];

    // Уже скачанное показывается сразу — без сети и без ожидания.
    if ([VKMediaCache hasKind:VKMediaKindDocument attachment:document]) {
        if (![VKQuickLook showFileAtPath:path from:controller]) {
            [self openInBrowser:document];
        }
        return;
    }

    // Чего система не понимает, того и качать незачем: такой вид всё
    // равно уйдёт в браузер.
    if (path.length == 0 || ![VKQuickLook understandsPath:path]) {
        [self openInBrowser:document];
        return;
    }

    [VKDownloader document:document completion:^(BOOL ok) {
        if (completion != NULL) completion();

        if (!ok) {
            [self openInBrowser:document];
            return;
        }

        NSString *ready = [VKMediaCache pathForKind:VKMediaKindDocument attachment:document];
        if (![VKQuickLook showFileAtPath:ready from:controller]) {
            [self openInBrowser:document];
        }
    }];
}

+ (void)openInBrowser:(VKAttachment *)attachment {
    NSString *address = [self webAddressFor:attachment];
    if (address.length == 0) return;

    NSURL *url = [NSURL URLWithString:address];
    if (url != nil) [[UIApplication sharedApplication] openURL:url];
}

/// Снимок открывается вместе с соседями: пролистать их, не выходя
/// из просмотрщика, — привычное поведение.
+ (void)showPicture:(VKAttachment *)attachment
         neighbours:(NSArray *)neighbours
               from:(UIViewController *)controller {
    NSMutableArray *pictures = [NSMutableArray array];
    NSInteger start = 0;

    for (NSUInteger i = 0; i < neighbours.count; i++) {
        VKAttachment *item = [neighbours objectAtIndex:i];

        BOOL image = (item.type == VKAttachmentTypePhoto
                      || item.type == VKAttachmentTypeGraffiti
                      || (item.type == VKAttachmentTypeDocument
                          && item.previewURL.length > 0));
        if (!image) continue;

        if (item == attachment) start = (NSInteger)pictures.count;
        [pictures addObject:item];
    }

    if (pictures.count == 0) [pictures addObject:attachment];

    VKPhotoViewerController *viewer =
        [[VKPhotoViewerController alloc] initWithAttachments:pictures startIndex:start];

    [controller presentModalViewController:viewer animated:YES];
}

@end
