//
//  VKVideo.m
//

#import "VKVideo.h"
#import "VKAttachment.h"
#import "VKJson.h"

@implementation VKVideo

+ (VKVideo *)videoFromJson:(NSDictionary *)json {
    if (![json isKindOfClass:[NSDictionary class]]) return nil;

    VKVideo *video = [[VKVideo alloc] init];

    video.ownerId = VKJsonLongLong(json, @"owner_id");
    video.videoId = VKJsonLongLong(json, @"id");
    video.accessKey = VKJsonString(json, @"access_key");

    video.title = VKJsonString(json, @"title");
    video.text = VKJsonString(json, @"description");
    video.date = VKJsonDouble(json, @"date");
    video.duration = VKJsonInteger(json, @"duration");

    video.views = VKJsonInteger(json, @"views");
    video.commentsCount = VKJsonInteger(json, @"comments");

    NSDictionary *likes = VKJsonDictionary(json, @"likes");
    video.likesCount = VKJsonInteger(likes, @"count");
    video.userLikes = VKJsonInteger(likes, @"user_likes") != 0;

    video.repostsCount = VKJsonInteger(VKJsonDictionary(json, @"reposts"), @"count");

    // can_* приходят не всегда: у чужой записи из ленты их может не быть
    // вовсе. Молчание считаем разрешением — сервер всё равно ответит
    // отказом, и это честнее, чем прятать кнопку у записи, где она нужна.
    video.canLike = [json objectForKey:@"can_like"] == nil || VKJsonInteger(json, @"can_like") != 0;
    video.canComment = [json objectForKey:@"can_comment"] == nil || VKJsonInteger(json, @"can_comment") != 0;
    video.canRepost = [json objectForKey:@"can_repost"] == nil || VKJsonInteger(json, @"can_repost") != 0;

    video.playerURL = VKJsonString(json, @"player");

    NSDictionary *restriction = VKJsonDictionary(json, @"restriction");
    if (restriction != nil && VKJsonInteger(restriction, @"can_play") == 0) {
        video.restrictionTitle = VKJsonString(restriction, @"title");
        video.restrictionText = VKJsonString(restriction, @"text");
    }

    // Кадр берём покрупнее: он растягивается на всю ширину экрана, пока
    // запись не началась. Массив `image` идёт от мелкого к крупному,
    // но полагаться на порядок не будем — ищем наибольший по ширине.
    NSArray *images = VKJsonArray(json, @"image");
    if (images.count == 0) images = VKJsonArray(json, @"first_frame");

    CGFloat widest = 0.0;
    for (NSUInteger i = 0; i < images.count; i++) {
        NSDictionary *size = VKJsonDictionaryAt(images, i);
        CGFloat width = (CGFloat)VKJsonDouble(size, @"width");
        NSString *url = VKJsonString(size, @"url");

        if (url.length > 0 && width > widest) {
            widest = width;
            video.previewURL = url;
        }
    }

    NSDictionary *files = VKJsonDictionary(json, @"files");

    video.files = [self filesFromJson:files];

    // hls у обычных записей, hls_ondemand — у тех, что сервер готовит
    // по запросу. Смысл один.
    video.hlsURL = VKJsonString(files, @"hls");
    if (video.hlsURL.length == 0) video.hlsURL = VKJsonString(files, @"hls_ondemand");

    return video;
}

/**
 * Разобрать `files` в «высота кадра → ссылка».
 *
 * Ключи там разные: mp4_144 … mp4_2160 — это наши, а hls, dash_sep,
 * dash_webm, failover_host — чужие. Перебираем ключи, а не спрашиваем
 * известный список: ВКонтакте добавляет качества (2160 появилось позже
 * прочих), и список пришлось бы догонять.
 */
+ (NSDictionary *)filesFromJson:(NSDictionary *)files {
    if (files.count == 0) return nil;

    NSMutableDictionary *found = [NSMutableDictionary dictionary];

    NSArray *keys = [files allKeys];
    for (NSUInteger i = 0; i < keys.count; i++) {
        NSString *key = [keys objectAtIndex:i];
        if (![key isKindOfClass:[NSString class]]) continue;
        if (![key hasPrefix:@"mp4_"]) continue;

        NSInteger height = [[key substringFromIndex:4] integerValue];
        NSString *url = VKJsonString(files, key);

        if (height > 0 && url.length > 0) {
            [found setObject:url forKey:[NSNumber numberWithInteger:height]];
        }
    }

    return found.count > 0 ? found : nil;
}

- (NSString *)identifier {
    NSString *identifier = [NSString stringWithFormat:@"%lld_%lld", self.ownerId, self.videoId];

    if (self.accessKey.length > 0) {
        identifier = [identifier stringByAppendingFormat:@"_%@", self.accessKey];
    }

    return identifier;
}

- (NSArray *)qualities {
    if (self.files.count == 0) return [NSArray array];

    return [[self.files allKeys] sortedArrayUsingSelector:@selector(compare:)];
}

- (NSInteger)qualityNearest:(NSInteger)quality {
    NSArray *available = [self qualities];
    if (available.count == 0) return 0;

    NSInteger best = [[available objectAtIndex:0] integerValue];

    for (NSUInteger i = 0; i < available.count; i++) {
        NSInteger value = [[available objectAtIndex:i] integerValue];
        if (value <= quality && value > best) best = value;
    }

    return best;
}

- (NSString *)urlForQuality:(NSInteger)quality {
    NSNumber *key = [NSNumber numberWithInteger:[self qualityNearest:quality]];
    return [self.files objectForKey:key];
}

- (BOOL)hasFiles { return self.files.count > 0; }

@end
