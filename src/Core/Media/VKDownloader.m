//
//  VKDownloader.m
//

#import "VKDownloader.h"
#import "VKAttachment.h"
#import "VKMediaCache.h"
#import "VKHttp.h"
#import "VKHls.h"

/// Кто качается сейчас — по ключу «вид_владелец_номер». Нужно, чтобы
/// второе нажатие на ту же кнопку не начинало вторую загрузку.
static NSMutableSet *VKDownloaderActive(void) {
    static NSMutableSet *active = nil;
    static dispatch_once_t once;

    dispatch_once(&once, ^{ active = [[NSMutableSet alloc] init]; });

    return active;
}

/// Очередь одна на всё приложение и последовательная: см. VKDownloader.h.
static dispatch_queue_t VKDownloaderQueue(void) {
    static dispatch_queue_t queue = NULL;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        queue = dispatch_queue_create("ru.computershik.vk2u.download", NULL);
    });

    return queue;
}

static NSString *VKDownloaderKey(VKMediaKind kind, VKAttachment *attachment) {
    return [NSString stringWithFormat:@"%ld_%lld_%lld", (long)kind,
            attachment.ownerId, attachment.itemId];
}

@implementation VKDownloader

+ (BOOL)isDownloading:(VKAttachment *)attachment {
    NSMutableSet *active = VKDownloaderActive();

    @synchronized (active) {
        return [active containsObject:VKDownloaderKey(VKMediaKindAudio, attachment)]
            || [active containsObject:VKDownloaderKey(VKMediaKindDocument, attachment)];
    }
}

+ (void)start:(VKAttachment *)attachment
         kind:(VKMediaKind)kind
   completion:(void (^)(BOOL ok))completion {

    if (attachment == nil || attachment.url.length == 0) {
        if (completion != nil) completion(NO);
        return;
    }

    if ([VKMediaCache hasKind:kind attachment:attachment]) {
        if (completion != nil) completion(YES);
        return;
    }

    NSString *key = VKDownloaderKey(kind, attachment);
    NSMutableSet *active = VKDownloaderActive();

    @synchronized (active) {
        if ([active containsObject:key]) return;
        [active addObject:key];
    }

    NSString *address = attachment.url;

    dispatch_async(VKDownloaderQueue(), ^{
        NSData *data = [VKHttp dataWithContentsOfURLString:address];

        // Музыка приходит плейлистом, а не звуком: собираем из кусков.
        // Признак — само содержимое, а не расширение: ссылки ВКонтакте
        // на .m3u8 не заканчиваются.
        if (kind == VKMediaKindAudio && [VKHls looksLikePlaylist:data]) {
            data = [VKHls audioFromPlaylist:data address:address progress:nil];
        }

        BOOL ok = [VKMediaCache save:data kind:kind attachment:attachment];

        if (!ok) {
            NSLog(@"[VK2U/скачивание] не вышло: «%@»", attachment.title);
        }

        @synchronized (active) { [active removeObject:key]; }

        if (completion == nil) return;

        dispatch_async(dispatch_get_main_queue(), ^{ completion(ok); });
    });
}

+ (void)audio:(VKAttachment *)track completion:(void (^)(BOOL ok))completion {
    [self start:track kind:VKMediaKindAudio completion:completion];
}

+ (void)document:(VKAttachment *)document completion:(void (^)(BOOL ok))completion {
    [self start:document kind:VKMediaKindDocument completion:completion];
}

@end
