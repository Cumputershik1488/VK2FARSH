//
//  VKMediaCache.m
//

#import "VKMediaCache.h"
#import "VKAttachment.h"

/// Опись лежит рядом со скачанным и переживает перезапуск. Формат —
/// обычный plist: словарь «ключ → что это было».
static NSString *const VKMediaIndexName = @"index.plist";

@implementation VKMediaCache

/**
 * Папка вида.
 *
 * Путь считается один раз на запуск, и папка тогда же создаётся. Раньше
 * здесь было createDirectory на каждый вызов — а вызывается это из ячейки
 * списка, то есть по десятку раз на каждое движение пальцем. На iPhone 4
 * такие мелочи и складываются в «тормозит».
 */
+ (NSString *)folderForKind:(VKMediaKind)kind {
    static NSString *folders[2] = { nil, nil };
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        NSArray *places = NSSearchPathForDirectoriesInDomains(NSCachesDirectory,
                                                              NSUserDomainMask, YES);
        if (places.count == 0) return;

        NSArray *names = [NSArray arrayWithObjects:@"audio", @"documents", nil];

        for (NSUInteger i = 0; i < names.count; i++) {
            NSString *folder = [[places objectAtIndex:0] stringByAppendingPathComponent:
                                [names objectAtIndex:i]];

            [[NSFileManager defaultManager] createDirectoryAtPath:folder
                                      withIntermediateDirectories:YES
                                                       attributes:nil
                                                            error:NULL];

            folders[i] = folder;
        }
    });

    return folders[(kind == VKMediaKindAudio) ? 0 : 1];
}

/// «владелец_номер» — по нему файл и опознаётся.
+ (NSString *)keyFor:(VKAttachment *)attachment {
    if (attachment.ownerId == 0 && attachment.itemId == 0) return nil;

    return [NSString stringWithFormat:@"%lld_%lld", attachment.ownerId, attachment.itemId];
}

/**
 * Расширение файла.
 *
 * У документа оно своё и важно: по нему система решает, чем показывать
 * (см. VKQuickLook.h). У песни — mp3 независимо от того, пришла она
 * файлом или плейлистом: из плейлиста мы вынимаем обычные кадры MP3
 * или AAC, и проигрыватель определяет их сам.
 */
+ (NSString *)extensionFor:(VKAttachment *)attachment kind:(VKMediaKind)kind {
    if (kind == VKMediaKindAudio) return @"mp3";

    NSString *extension = [[attachment.url componentsSeparatedByString:@"?"]
                           objectAtIndex:0].pathExtension;

    if (extension.length == 0) extension = attachment.title.pathExtension;
    if (extension.length == 0 || extension.length > 8) extension = @"dat";

    return [extension lowercaseString];
}

+ (NSString *)pathForKind:(VKMediaKind)kind attachment:(VKAttachment *)attachment {
    NSString *key = [self keyFor:attachment];
    NSString *folder = [self folderForKind:kind];

    if (key.length == 0 || folder.length == 0) return nil;

    return [folder stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@.%@", key,
             [self extensionFor:attachment kind:kind]]];
}

+ (BOOL)hasKind:(VKMediaKind)kind attachment:(VKAttachment *)attachment {
    NSString *path = [self pathForKind:kind attachment:attachment];
    if (path.length == 0) return NO;

    return [[NSFileManager defaultManager] fileExistsAtPath:path];
}

#pragma mark - Опись

+ (NSString *)indexPathForKind:(VKMediaKind)kind {
    NSString *folder = [self folderForKind:kind];
    return folder.length > 0 ? [folder stringByAppendingPathComponent:VKMediaIndexName] : nil;
}

+ (NSMutableDictionary *)indexForKind:(VKMediaKind)kind {
    NSString *path = [self indexPathForKind:kind];
    if (path.length == 0) return [NSMutableDictionary dictionary];

    NSDictionary *stored = [NSDictionary dictionaryWithContentsOfFile:path];
    return stored != nil ? [stored mutableCopy] : [NSMutableDictionary dictionary];
}

+ (void)writeIndex:(NSDictionary *)index forKind:(VKMediaKind)kind {
    NSString *path = [self indexPathForKind:kind];
    if (path.length > 0) [index writeToFile:path atomically:YES];
}

#pragma mark - Запись и чтение

+ (BOOL)save:(NSData *)data kind:(VKMediaKind)kind attachment:(VKAttachment *)attachment {
    NSString *path = [self pathForKind:kind attachment:attachment];
    if (data.length == 0 || path.length == 0) return NO;

    if (![data writeToFile:path atomically:YES]) {
        NSLog(@"[VK2U/кеш] не записалось: %@", [path lastPathComponent]);
        return NO;
    }

    NSMutableDictionary *about = [NSMutableDictionary dictionary];

    [about setObject:(attachment.title != nil ? attachment.title : @"") forKey:@"title"];
    [about setObject:(attachment.subtitle != nil ? attachment.subtitle : @"") forKey:@"subtitle"];
    [about setObject:[NSNumber numberWithInteger:attachment.duration] forKey:@"duration"];
    [about setObject:[NSNumber numberWithLongLong:attachment.ownerId] forKey:@"owner"];
    [about setObject:[NSNumber numberWithLongLong:attachment.itemId] forKey:@"item"];
    [about setObject:[path lastPathComponent] forKey:@"file"];

    if (attachment.previewURL.length > 0) {
        [about setObject:attachment.previewURL forKey:@"preview"];
    }

    NSMutableDictionary *index = [self indexForKind:kind];
    [index setObject:about forKey:[self keyFor:attachment]];
    [self writeIndex:index forKind:kind];

    NSLog(@"[VK2U/кеш] сохранено: %@ (%lu Б)", [path lastPathComponent],
          (unsigned long)data.length);

    return YES;
}

+ (void)removeKind:(VKMediaKind)kind attachment:(VKAttachment *)attachment {
    NSString *path = [self pathForKind:kind attachment:attachment];
    if (path.length > 0) [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];

    NSMutableDictionary *index = [self indexForKind:kind];
    [index removeObjectForKey:[self keyFor:attachment]];
    [self writeIndex:index forKind:kind];
}

+ (NSArray *)storedOfKind:(VKMediaKind)kind {
    NSString *folder = [self folderForKind:kind];
    if (folder.length == 0) return [NSArray array];

    NSMutableDictionary *index = [self indexForKind:kind];
    NSMutableArray *found = [NSMutableArray array];
    NSMutableArray *lost = [NSMutableArray array];

    NSFileManager *manager = [NSFileManager defaultManager];

    for (NSString *key in index) {
        NSDictionary *about = [index objectForKey:key];
        NSString *path = [folder stringByAppendingPathComponent:
                          [about objectForKey:@"file"]];

        // Файла нет — система почистила Caches. Из описи такую запись
        // убираем: показывать песню, которой уже нет, хуже, чем не
        // показывать вовсе.
        if (![manager fileExistsAtPath:path]) {
            [lost addObject:key];
            continue;
        }

        VKAttachment *attachment = [[VKAttachment alloc] init];

        attachment.type = (kind == VKMediaKindAudio)
            ? VKAttachmentTypeAudio : VKAttachmentTypeDocument;

        attachment.title = [about objectForKey:@"title"];
        attachment.subtitle = [about objectForKey:@"subtitle"];
        attachment.duration = [[about objectForKey:@"duration"] integerValue];
        attachment.ownerId = [[about objectForKey:@"owner"] longLongValue];
        attachment.itemId = [[about objectForKey:@"item"] longLongValue];
        attachment.previewURL = [about objectForKey:@"preview"];

        // Адрес — путь к файлу: по нему проигрыватель возьмёт песню
        // прямо с устройства, и сеть для этого не нужна вовсе.
        attachment.url = path;

        [found addObject:attachment];
    }

    if (lost.count > 0) {
        [index removeObjectsForKeys:lost];
        [self writeIndex:index forKind:kind];
    }

    return found;
}

#pragma mark - Уборка

+ (unsigned long long)size {
    NSFileManager *manager = [NSFileManager defaultManager];
    unsigned long long total = 0;

    VKMediaKind kinds[] = { VKMediaKindAudio, VKMediaKindDocument };

    for (int i = 0; i < 2; i++) {
        NSString *folder = [self folderForKind:kinds[i]];
        if (folder.length == 0) continue;

        NSArray *names = [manager contentsOfDirectoryAtPath:folder error:NULL];

        for (NSString *name in names) {
            NSDictionary *about = [manager attributesOfItemAtPath:
                                   [folder stringByAppendingPathComponent:name]
                                                            error:NULL];
            total += [[about objectForKey:NSFileSize] unsignedLongLongValue];
        }
    }

    return total;
}

+ (void)clear {
    NSFileManager *manager = [NSFileManager defaultManager];
    VKMediaKind kinds[] = { VKMediaKindAudio, VKMediaKindDocument };

    for (int i = 0; i < 2; i++) {
        NSString *folder = [self folderForKind:kinds[i]];
        if (folder.length == 0) continue;

        NSArray *names = [manager contentsOfDirectoryAtPath:folder error:NULL];

        for (NSString *name in names) {
            [manager removeItemAtPath:[folder stringByAppendingPathComponent:name]
                                error:NULL];
        }
    }
}

@end
