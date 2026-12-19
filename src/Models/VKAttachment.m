//
//  VKAttachment.m
//

#import "VKAttachment.h"
#import "VKJson.h"
#import "VKFormat.h"

@implementation VKAttachment

#pragma mark - Размеры фотографий

/**
 * Выбор размера.
 *
 * ВКонтакте отдаёт каждую фотографию в десятке размеров, помеченных буквами:
 * s — 75 точек, m — 130, x — 604, y — 807, z — 1080, w — 2560, а также
 * o, p, q, r с обрезкой. Порядок в массиве не оговорен, поэтому выбирается
 * не «первый подходящий», а наименьший из тех, что не мельче нужного, —
 * и только если такого нет, берётся самый большой.
 *
 * Это не мелочь: на телефоне 2011 года лишняя разница между 2560 и 604
 * точками — это секунда ожидания и мегабайт трафика на каждую картинку.
 */
+ (CGFloat)pictureWidth {
    static CGFloat width = 0;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        if (UI_USER_INTERFACE_IDIOM() != UIUserInterfaceIdiomPad) {
            width = 604.0;
            return;
        }

        CGSize screen = [UIScreen mainScreen].bounds.size;

        CGFloat scale = 1.0;
        if ([[UIScreen mainScreen] respondsToSelector:@selector(scale)]) {
            scale = [UIScreen mainScreen].scale;
        }

        // Широкая сторона: карточка ленты занимает её целиком, когда
        // планшет лежит. Умножаем на плотность — просить надо пиксели,
        // а не точки.
        width = MAX(screen.width, screen.height) * scale;
    });

    return width;
}

+ (NSString *)photoURLFromJson:(NSDictionary *)photo forWidth:(CGFloat)width {
    NSArray *sizes = VKJsonArray(photo, @"sizes");

    if (sizes.count == 0) {
        // Старый вид ответа — отдельные ключи. Встречается в пересланных
        // сообщениях, сохранённых давно.
        NSString *fallback = VKJsonString(photo, @"photo_604");
        if (fallback == nil) fallback = VKJsonString(photo, @"photo_130");
        if (fallback == nil) fallback = VKJsonString(photo, @"photo_75");
        return fallback;
    }

    NSString *best = nil;
    CGFloat bestWidth = 0;
    NSString *largest = nil;
    CGFloat largestWidth = 0;

    for (NSUInteger i = 0; i < sizes.count; i++) {
        NSDictionary *size = VKJsonDictionaryAt(sizes, i);

        // Адрес размера называется то `url`, то `src`: у фотографии —
        // первым, у превью документа — вторым. Проверено по дампу:
        // из-за этого у снимков, присланных документом, картинки
        // не было вовсе, и они показывались строкой.
        NSString *url = VKJsonString(size, @"url");
        if (url == nil) url = VKJsonString(size, @"src");
        if (url == nil) continue;

        CGFloat sizeWidth = (CGFloat)VKJsonDouble(size, @"width");

        // Ширина бывает нулевой — тогда судим по букве.
        if (sizeWidth <= 0) {
            NSString *letter = VKJsonString(size, @"type");
            if ([letter isEqualToString:@"s"]) sizeWidth = 75;
            else if ([letter isEqualToString:@"m"]) sizeWidth = 130;
            else if ([letter isEqualToString:@"x"]) sizeWidth = 604;
            else if ([letter isEqualToString:@"y"]) sizeWidth = 807;
            else if ([letter isEqualToString:@"z"]) sizeWidth = 1080;
            else if ([letter isEqualToString:@"w"]) sizeWidth = 2560;
            else sizeWidth = 604;
        }

        if (sizeWidth > largestWidth) {
            largestWidth = sizeWidth;
            largest = url;
        }

        if (sizeWidth >= width && (best == nil || sizeWidth < bestWidth)) {
            bestWidth = sizeWidth;
            best = url;
        }
    }

    return best != nil ? best : largest;
}

+ (void)fillPreviewSizeFrom:(NSDictionary *)photo into:(VKAttachment *)attachment {
    NSArray *sizes = VKJsonArray(photo, @"sizes");
    CGFloat width = 0, height = 0;

    for (NSUInteger i = 0; i < sizes.count; i++) {
        NSDictionary *size = VKJsonDictionaryAt(sizes, i);
        CGFloat sizeWidth = (CGFloat)VKJsonDouble(size, @"width");
        CGFloat sizeHeight = (CGFloat)VKJsonDouble(size, @"height");

        if (sizeWidth > width && sizeHeight > 0) {
            width = sizeWidth;
            height = sizeHeight;
        }
    }

    attachment.previewWidth = width;
    attachment.previewHeight = height;
}

/**
 * Картинка вложения, в каком бы виде она ни лежала.
 *
 * Единого поля у ВКонтакте нет: у фотографии это `sizes`, у видео — `image`,
 * у обложки подборки — `photo_600`, у товара — `thumb_photo` строкой,
 * у стикера — `images`. Перечислять эти места в каждой ветке разбора
 * значило бы переписать один и тот же десяток строк полтора десятка раз.
 *
 * Возвращает адрес и заполняет размеры, если они известны.
 */
/// Похож ли адрес на картинку. Проверяется по расширению и по узлу:
/// у ВКонтакте снимки раздаются с userphoto и userapi, кадры видео —
/// с okcdn.
+ (BOOL)looksLikeImage:(NSString *)address {
    NSString *lower = [address lowercaseString];

    NSArray *marks = [NSArray arrayWithObjects:@".jpg", @".jpeg", @".png", @".gif",
                                               @".webp", @"userphoto", @"userapi",
                                               @"okcdn", @"getvideopreview", nil];

    for (NSUInteger i = 0; i < marks.count; i++) {
        if ([lower rangeOfString:[marks objectAtIndex:i]].location != NSNotFound) return YES;
    }

    return NO;
}

+ (NSString *)anyImageIn:(NSDictionary *)body
                forWidth:(CGFloat)width
                    into:(VKAttachment *)attachment {
    if (![body isKindOfClass:[NSDictionary class]]) return nil;

    // 1. Набор размеров — как у фотографии.
    if (VKJsonArray(body, @"sizes") != nil) {
        NSString *found = [self photoURLFromJson:body forWidth:width];
        if (found.length > 0) {
            if (attachment != nil) [self fillPreviewSizeFrom:body into:attachment];
            return found;
        }
    }

    // 2. Массивы url/width/height — у видео, стикеров, ссылок каталога.
    NSArray *lists = [NSArray arrayWithObjects:@"image", @"images", @"photo_sizes", nil];

    for (NSUInteger i = 0; i < lists.count; i++) {
        NSArray *images = VKJsonArray(body, [lists objectAtIndex:i]);
        NSString *best = nil;
        CGFloat bestWidth = 0;

        for (NSUInteger k = 0; k < images.count; k++) {
            NSDictionary *image = VKJsonDictionaryAt(images, k);

            NSString *url = VKJsonString(image, @"url");
            if (url.length == 0) url = VKJsonString(image, @"src");

            CGFloat size = (CGFloat)VKJsonDouble(image, @"width");

            if (url.length == 0) continue;

            // Ближайший размер не меньше нужного, а если таких нет —
            // самый крупный из тех, что есть.
            BOOL better = (best == nil)
                || (size >= width && (bestWidth < width || size < bestWidth))
                || (bestWidth < width && size > bestWidth);

            if (better) {
                best = url;
                bestWidth = size;

                if (attachment != nil) {
                    attachment.previewWidth = size;
                    attachment.previewHeight = (CGFloat)VKJsonDouble(image, @"height");
                }
            }
        }

        if (best.length > 0) return best;
    }

    // 3. Готовые адреса под фиксированные размеры.
    NSArray *keys = [NSArray arrayWithObjects:@"photo_1200", @"photo_800", @"photo_604",
                                              @"photo_600", @"photo_586", @"photo_300",
                                              @"photo_270", @"photo_200", @"photo_135",
                                              @"photo_130", @"thumb_256", @"thumb_photo",
                                              @"src_big", @"src", @"url", nil];

    for (NSUInteger i = 0; i < keys.count; i++) {
        NSString *key = [keys objectAtIndex:i];
        NSString *found = VKJsonString(body, key);

        if (![found hasPrefix:@"http"]) continue;

        // «url» — единственный ключ, который бывает и не картинкой:
        // у музыки под ним лежит mp3, у ссылки — чужая страница.
        // Поэтому его берём, только если это и правда изображение.
        if ([key isEqualToString:@"url"] && ![self looksLikeImage:found]) continue;

        return found;
    }

    // 4. Вложенные объекты, где картинка лежит на этаж глубже.
    NSArray *nested = [NSArray arrayWithObjects:@"photo", @"thumb", @"cover", @"image",
                                                @"preview", @"first_frame", nil];

    for (NSUInteger i = 0; i < nested.count; i++) {
        NSDictionary *inner = VKJsonDictionary(body, [nested objectAtIndex:i]);
        if (inner == nil) continue;

        NSString *found = [self anyImageIn:inner forWidth:width into:attachment];
        if (found.length > 0) return found;
    }

    return nil;
}

#pragma mark - Разбор

+ (VKAttachment *)attachmentFromJson:(NSDictionary *)json {
    NSString *kind = VKJsonString(json, @"type");
    if (kind.length == 0) return nil;

    VKAttachment *attachment = [[VKAttachment alloc] init];
    NSDictionary *body = VKJsonDictionary(json, kind);

    attachment.ownerId = VKJsonLongLong(body, @"owner_id");
    attachment.itemId = VKJsonLongLong(body, @"id");
    attachment.accessKey = VKJsonString(body, @"access_key");

    if ([kind isEqualToString:@"photo"]) {
        attachment.type = VKAttachmentTypePhoto;
        attachment.title = VKJsonString(body, @"text");
        attachment.previewURL = [self photoURLFromJson:body forWidth:[self pictureWidth]];
        attachment.url = [self photoURLFromJson:body forWidth:2560];
        [self fillPreviewSizeFrom:body into:attachment];

    } else if ([kind isEqualToString:@"video"]) {
        attachment.type = VKAttachmentTypeVideo;
        attachment.title = VKJsonString(body, @"title");
        attachment.duration = VKJsonInteger(body, @"duration");
        /*
         * Обложка у видеозаписи лежит не там, где у фотографии.
         *
         * У фотографии это массив `sizes`, а у видео — массив `image`,
         * с теми же полями url/width/height. Разбор шёл только по `sizes`,
         * и обложек в списке видео не было вовсе — это первое, что видно
         * на экране «Видео».
         */
        NSArray *images = VKJsonArray(body, @"image");
        CGFloat bestWidth = 0;

        for (NSUInteger i = 0; i < images.count; i++) {
            NSDictionary *image = VKJsonDictionaryAt(images, i);
            NSString *url = VKJsonString(image, @"url");
            CGFloat width = (CGFloat)VKJsonDouble(image, @"width");

            // Берём самую крупную до 800 точек: в списке картинка 120 точек
            // шириной, но она же идёт на весь экран при открытии.
            if (url != nil && width > bestWidth && width <= 800) {
                bestWidth = width;
                attachment.previewURL = url;
                attachment.previewWidth = width;
                attachment.previewHeight = (CGFloat)VKJsonDouble(image, @"height");
            }
        }

        if (attachment.previewURL == nil) {
            attachment.previewURL = [self photoURLFromJson:body forWidth:[self pictureWidth]];
        }
        if (attachment.previewURL == nil) {
            attachment.previewURL = VKJsonString(body, @"photo_640");
            if (attachment.previewURL == nil) attachment.previewURL = VKJsonString(body, @"photo_320");
            if (attachment.previewURL == nil) attachment.previewURL = VKJsonString(body, @"photo_130");
        }

        // Прямая ссылка на страницу проигрывателя — ею открывается всё,
        // для чего сервер не даёт файла (YouTube, трансляции, чужие записи).
        attachment.playerURL = VKJsonString(body, @"player");

        // Прямого адреса в ответе обычно нет — его отдаёт video.get
        // по запросу, и берётся он уже при открытии.
        NSDictionary *files = VKJsonDictionary(body, @"files");
        attachment.url = VKJsonString(files, @"mp4_480");
        if (attachment.url == nil) attachment.url = VKJsonString(files, @"mp4_360");
        if (attachment.url == nil) attachment.url = VKJsonString(files, @"mp4_240");
        if (attachment.url == nil) attachment.url = VKJsonString(files, @"mp4_720");

        attachment.subtitle = VKFormatDuration(attachment.duration);

    } else if ([kind isEqualToString:@"audio"]) {
        attachment.type = VKAttachmentTypeAudio;
        attachment.title = VKJsonString(body, @"title");
        attachment.subtitle = VKJsonString(body, @"artist");
        attachment.duration = VKJsonInteger(body, @"duration");
        attachment.url = VKJsonString(body, @"url");

        // Признак приходит числом и только у закрытых записей; у обычных
        // ключа нет вовсе, а VKJsonInteger отдаёт на это ноль.
        attachment.restricted = (VKJsonInteger(body, @"content_restricted") != 0);

        // Обложка альбома — для плеера и для полосы внизу экрана.
        // Лежит отдельным набором размеров внутри album.thumb.
        NSDictionary *album = VKJsonDictionary(body, @"album");
        NSDictionary *thumb = VKJsonDictionary(album, @"thumb");
        attachment.albumTitle = VKJsonString(album, @"title");
        attachment.previewURL = VKJsonString(thumb, @"photo_300");
        if (attachment.previewURL == nil) attachment.previewURL = VKJsonString(thumb, @"photo_270");
        if (attachment.previewURL == nil) attachment.previewURL = VKJsonString(thumb, @"photo_135");

        // Для плеера берём самую большую, какая есть: на iPad обложка
        // занимает пол-экрана, и снимок в 300 точек на ней размыт.
        attachment.coverURL = VKJsonString(thumb, @"photo_1200");
        if (attachment.coverURL == nil) attachment.coverURL = VKJsonString(thumb, @"photo_600");
        if (attachment.coverURL == nil) attachment.coverURL = attachment.previewURL;

    } else if ([kind isEqualToString:@"audio_message"]) {
        attachment.type = VKAttachmentTypeAudioMessage;
        attachment.duration = VKJsonInteger(body, @"duration");
        attachment.url = VKJsonString(body, @"link_mp3");
        attachment.title = @"Голосовое сообщение";
        attachment.subtitle = VKFormatDuration(attachment.duration);

    } else if ([kind isEqualToString:@"doc"]) {
        attachment.type = VKAttachmentTypeDocument;
        attachment.title = VKJsonString(body, @"title");
        attachment.url = VKJsonString(body, @"url");
        attachment.size = (unsigned long long)VKJsonDouble(body, @"size");
        attachment.subtitle = VKFormatBytes(attachment.size);

        NSDictionary *preview = VKJsonDictionary(body, @"preview");
        NSDictionary *previewPhoto = VKJsonDictionary(preview, @"photo");
        if (previewPhoto != nil) {
            attachment.previewURL = [self photoURLFromJson:previewPhoto forWidth:[self pictureWidth]];
            [self fillPreviewSizeFrom:previewPhoto into:attachment];
        }

    } else if ([kind isEqualToString:@"sticker"]) {
        attachment.type = VKAttachmentTypeSticker;
        attachment.title = @"Стикер";

        // У стикера свой набор размеров — images и images_with_background.
        NSArray *images = VKJsonArray(body, @"images");
        NSString *best = nil;
        CGFloat bestWidth = 0;

        for (NSUInteger i = 0; i < images.count; i++) {
            NSDictionary *image = VKJsonDictionaryAt(images, i);
            CGFloat width = (CGFloat)VKJsonDouble(image, @"width");
            NSString *url = VKJsonString(image, @"url");

            // 128 точек — то, во что стикер рисуется в переписке; больше
            // грузить незачем.
            if (url != nil && width >= 128 && (best == nil || width < bestWidth)) {
                best = url;
                bestWidth = width;
            }
        }

        attachment.previewURL = best;
        attachment.url = best;
        attachment.previewWidth = attachment.previewHeight = bestWidth > 0 ? bestWidth : 128;

    } else if ([kind isEqualToString:@"link"]) {
        attachment.type = VKAttachmentTypeLink;
        attachment.title = VKJsonString(body, @"title");
        attachment.subtitle = VKJsonString(body, @"caption");
        if (attachment.subtitle == nil) attachment.subtitle = VKJsonString(body, @"description");
        attachment.url = VKJsonString(body, @"url");

        NSDictionary *photo = VKJsonDictionary(body, @"photo");
        if (photo != nil) attachment.previewURL = [self photoURLFromJson:photo forWidth:[self pictureWidth]];

    } else if ([kind isEqualToString:@"wall"] || [kind isEqualToString:@"wall_reply"]) {
        attachment.type = VKAttachmentTypeWall;
        attachment.title = @"Запись со стены";
        attachment.subtitle = VKFormatPlainText(VKJsonString(body, @"text"));
        attachment.ownerId = VKJsonLongLong(body, @"owner_id");
        if (attachment.ownerId == 0) attachment.ownerId = VKJsonLongLong(body, @"to_id");
        if (attachment.ownerId == 0) attachment.ownerId = VKJsonLongLong(body, @"from_id");

        // У пересланной записи свои вложения — из них и берётся картинка.
        // Без неё репост выглядит строкой «Запись со стены» и ничем больше,
        // хотя в нём чаще всего снимок.
        NSArray *inner = [self attachmentsFromJson:VKJsonArray(body, @"attachments")];

        for (NSUInteger i = 0; i < inner.count; i++) {
            VKAttachment *item = [inner objectAtIndex:i];
            if (item.previewURL.length == 0) continue;

            attachment.previewURL = item.previewURL;
            attachment.previewWidth = item.previewWidth;
            attachment.previewHeight = item.previewHeight;
            break;
        }

        if (attachment.subtitle.length == 0 && inner.count > 0) {
            attachment.subtitle = [[inner objectAtIndex:0] summary];
        }

    } else if ([kind isEqualToString:@"poll"]) {
        attachment.type = VKAttachmentTypePoll;
        attachment.title = @"Опрос";
        attachment.subtitle = VKJsonString(body, @"question");

    } else if ([kind isEqualToString:@"gift"]) {
        attachment.type = VKAttachmentTypeGift;
        attachment.title = @"Подарок";
        attachment.previewURL = VKJsonString(body, @"thumb_256");

    } else if ([kind isEqualToString:@"graffiti"]) {
        // Рисунок вместо сообщения. Показывается картинкой, как стикер,
        // но своего размера: граффити бывают широкими.
        attachment.type = VKAttachmentTypeGraffiti;
        attachment.title = @"Граффити";

        // Картинка есть не всегда: в нынешних ответах под `url` лежит
        // не сам рисунок, а страница документа (проверено по дампу).
        // Тогда граффити показывается строкой и открывается в браузере.
        attachment.previewURL = [self anyImageIn:body forWidth:[self pictureWidth] into:attachment];
        attachment.url = VKJsonString(body, @"url");

        if (attachment.previewWidth == 0) {
            attachment.previewWidth = (CGFloat)VKJsonDouble(body, @"width");
            attachment.previewHeight = (CGFloat)VKJsonDouble(body, @"height");
        }

    } else if ([kind isEqualToString:@"audio_playlist"] || [kind isEqualToString:@"playlist"]) {
        attachment.type = VKAttachmentTypePlaylist;
        attachment.title = VKJsonString(body, @"title");
        if (attachment.title.length == 0) attachment.title = @"Подборка";

        NSInteger count = VKJsonInteger(body, @"count");
        NSString *author = VKJsonString(body, @"description");

        attachment.subtitle = author.length > 0 ? author
            : (count > 0 ? [NSString stringWithFormat:@"%@ %@", VKFormatCount(count),
                            VKPlural(count, @"запись", @"записи", @"записей")] : @"");

        attachment.previewURL = [self anyImageIn:body forWidth:300 into:nil];
        attachment.coverURL = [self anyImageIn:body forWidth:1200 into:nil];

    } else if ([kind isEqualToString:@"podcast"]) {
        attachment.type = VKAttachmentTypePodcast;
        attachment.title = VKJsonString(body, @"title");
        attachment.subtitle = VKJsonString(body, @"artist");
        attachment.duration = VKJsonInteger(body, @"duration");
        attachment.url = VKJsonString(body, @"url");
        attachment.previewURL = [self anyImageIn:body forWidth:300 into:nil];

    } else if ([kind isEqualToString:@"market"]) {
        attachment.type = VKAttachmentTypeMarket;
        attachment.title = VKJsonString(body, @"title");

        // Цена приходит готовой строкой с валютой — своей возиться незачем.
        NSString *price = VKJsonString(VKJsonDictionary(body, @"price"), @"text");
        attachment.subtitle = price.length > 0 ? price : VKJsonString(body, @"description");

        attachment.previewURL = [self anyImageIn:body forWidth:[self pictureWidth] into:attachment];

    } else if ([kind isEqualToString:@"market_album"]) {
        attachment.type = VKAttachmentTypeMarketAlbum;
        attachment.title = VKJsonString(body, @"title");
        attachment.subtitle = @"Подборка товаров";
        attachment.previewURL = [self anyImageIn:body forWidth:[self pictureWidth] into:attachment];

    } else if ([kind isEqualToString:@"album"] || [kind isEqualToString:@"photo_album"]) {
        attachment.type = VKAttachmentTypeAlbum;
        attachment.title = VKJsonString(body, @"title");

        NSInteger count = VKJsonInteger(body, @"size");
        attachment.subtitle = count > 0
            ? [NSString stringWithFormat:@"%@ %@", VKFormatCount(count),
               VKPlural(count, @"фотография", @"фотографии", @"фотографий")]
            : @"Фотоальбом";

        attachment.previewURL = [self anyImageIn:body forWidth:[self pictureWidth] into:attachment];

    } else if ([kind isEqualToString:@"story"]) {
        attachment.type = VKAttachmentTypeStory;
        attachment.title = @"История";
        attachment.subtitle = VKJsonBool(body, @"is_expired") ? @"истекла" : @"";

        // У истории картинка либо своя, либо первый кадр видео.
        attachment.previewURL = [self anyImageIn:VKJsonDictionary(body, @"photo")
                                        forWidth:[self pictureWidth] into:attachment];
        if (attachment.previewURL == nil) {
            attachment.previewURL = [self anyImageIn:VKJsonDictionary(body, @"video")
                                            forWidth:[self pictureWidth] into:attachment];
        }

        attachment.url = VKJsonString(body, @"track_code") != nil
            ? [NSString stringWithFormat:@"https://vk.com/story%lld_%lld",
               attachment.ownerId, attachment.itemId] : nil;

    } else if ([kind isEqualToString:@"narrative"]) {
        attachment.type = VKAttachmentTypeNarrative;
        attachment.title = VKJsonString(body, @"title");
        attachment.subtitle = @"Сюжет";
        attachment.previewURL = [self anyImageIn:body forWidth:[self pictureWidth] into:attachment];

    } else if ([kind isEqualToString:@"article"]) {
        attachment.type = VKAttachmentTypeArticle;
        attachment.title = VKJsonString(body, @"title");
        attachment.subtitle = VKJsonString(body, @"subtitle");

        // Имя автора у статьи лежит отдельным полем, а не внутри `owner`:
        // проверено по дампу — там `owner_name` и `owner_photo`.
        if (attachment.subtitle.length == 0) {
            attachment.subtitle = VKJsonString(body, @"owner_name");
        }

        attachment.url = VKJsonString(body, @"url");
        if (attachment.url.length == 0) attachment.url = VKJsonString(body, @"view_url");
        attachment.previewURL = [self anyImageIn:body forWidth:[self pictureWidth] into:attachment];

    } else if ([kind isEqualToString:@"note"]) {
        attachment.type = VKAttachmentTypeNote;
        attachment.title = VKJsonString(body, @"title");
        if (attachment.title.length == 0) attachment.title = @"Заметка";
        attachment.subtitle = VKJsonString(body, @"text");
        attachment.url = VKJsonString(body, @"view_url");

    } else if ([kind isEqualToString:@"page"] || [kind isEqualToString:@"wiki"]) {
        attachment.type = VKAttachmentTypePage;
        attachment.title = VKJsonString(body, @"title");
        if (attachment.title.length == 0) attachment.title = @"Вики-страница";
        attachment.subtitle = VKJsonString(body, @"group_name");
        attachment.url = VKJsonString(body, @"view_url");

    } else if ([kind isEqualToString:@"event"]) {
        attachment.type = VKAttachmentTypeEvent;
        attachment.title = VKJsonString(body, @"text");
        if (attachment.title.length == 0) attachment.title = @"Встреча";

        NSTimeInterval when = VKJsonDouble(body, @"time");
        attachment.subtitle = when > 0
            ? VKFormatFullDate(when) : VKJsonString(body, @"address");

    } else if ([kind isEqualToString:@"call"]) {
        attachment.type = VKAttachmentTypeCall;
        attachment.title = @"Звонок";
        attachment.duration = VKJsonInteger(body, @"duration");

        NSString *state = VKJsonString(body, @"state");

        if ([state isEqualToString:@"canceled_by_initiator"]) {
            attachment.subtitle = @"отменён";
        } else if ([state isEqualToString:@"canceled_by_receiver"]) {
            attachment.subtitle = @"отклонён";
        } else if (attachment.duration > 0) {
            attachment.subtitle = VKFormatDuration(attachment.duration);
        } else {
            attachment.subtitle = @"без ответа";
        }

    } else if ([kind isEqualToString:@"money_transfer"] || [kind isEqualToString:@"money_request"]) {
        attachment.type = VKAttachmentTypeMoney;
        attachment.title = [kind isEqualToString:@"money_request"] ? @"Просьба о переводе" : @"Денежный перевод";

        NSDictionary *amount = VKJsonDictionary(body, @"amount");
        if (amount == nil) amount = VKJsonDictionary(VKJsonDictionary(body, @"transfer"), @"amount");

        attachment.subtitle = VKJsonString(amount, @"text");

    } else if ([kind isEqualToString:@"textlive"] || [kind isEqualToString:@"textpost"]) {
        attachment.type = VKAttachmentTypeTextLive;
        attachment.title = VKJsonString(body, @"title");
        if (attachment.title.length == 0) attachment.title = @"Текстовая трансляция";
        attachment.subtitle = VKJsonString(body, @"text");
        attachment.url = VKJsonString(body, @"url");

    } else if ([kind isEqualToString:@"pretty_cards"]) {
        attachment.type = VKAttachmentTypeCards;

        // Карусель: карточек бывает до десяти, но в ленте видна первая,
        // а остальные считаются в подписи.
        NSArray *cards = VKJsonArray(body, @"cards");
        NSDictionary *first = VKJsonDictionaryAt(cards, 0);

        attachment.title = VKJsonString(first, @"title");
        if (attachment.title.length == 0) attachment.title = @"Карточки";

        attachment.subtitle = cards.count > 1
            ? [NSString stringWithFormat:@"%lu %@", (unsigned long)cards.count,
               VKPlural((long long)cards.count, @"карточка", @"карточки", @"карточек")]
            : VKJsonString(first, @"price");

        attachment.url = VKJsonString(first, @"link_url");
        attachment.previewURL = [self anyImageIn:first forWidth:[self pictureWidth] into:attachment];

    } else if ([kind isEqualToString:@"video_message"]) {
        attachment.type = VKAttachmentTypeVideoMessage;
        attachment.title = @"Видеосообщение";
        attachment.duration = VKJsonInteger(body, @"duration");
        attachment.subtitle = VKFormatDuration(attachment.duration);
        attachment.previewURL = [self anyImageIn:body forWidth:300 into:attachment];

    } else if ([kind isEqualToString:@"action_button"]) {
        /*
         * Кнопка под записью: «Перейти», «Поддержать автора · 100 ₽ в месяц».
         *
         * Раньше она пропускалась молча — и правильно делала, пока
         * показывалась строкой «action_button» со значком документа.
         * Но у неё есть и название, и адрес (`action.url`), а сам ВКонтакте
         * рисует её кнопкой под записью. Значит, показывать её стоит —
         * просто не как вложение, а как то, чем она и является.
         */
        attachment.type = VKAttachmentTypeAction;
        attachment.title = VKJsonString(body, @"title");

        NSDictionary *action = VKJsonDictionary(body, @"action");
        attachment.url = VKJsonString(action, @"url");

        if (attachment.url.length == 0) {
            attachment.url = VKJsonString(VKJsonDictionary(action, @"target"), @"url");
        }

        if (attachment.title.length == 0) return nil;

    } else if ([kind isEqualToString:@"curator"] || [kind isEqualToString:@"artist"]) {
        attachment.type = VKAttachmentTypeCurator;
        attachment.title = VKJsonString(body, @"name");
        attachment.subtitle = [kind isEqualToString:@"artist"] ? @"Исполнитель" : @"Куратор";
        attachment.url = VKJsonString(body, @"url");
        attachment.previewURL = [self anyImageIn:body forWidth:300 into:nil];

    } else {
        /*
         * Неизвестный вид вложения не показывается вовсе.
         *
         * Раньше в заголовок строки попадало само имя вида — и под записью
         * появлялась строка «action_button» с значком документа. Показать
         * то, чего не понимаешь, хуже, чем не показать ничего: человек
         * видит мусор и думает, что это вложение.
         *
         * В журнал имя пишется — по нему видно, что стоит добавить.
         */
        NSString *title = VKJsonString(body, @"title");
        if (title.length == 0) title = VKJsonString(body, @"name");
        if (title.length == 0) title = VKJsonString(body, @"text");

        NSString *image = [self anyImageIn:body forWidth:[self pictureWidth] into:attachment];

        // Заголовок или картинка есть — покажем как есть: пусть вид нам
        // и незнаком, человеку видно, что во вложении что-то осмысленное.
        // Ни того, ни другого нет — значит, это служебное поле
        // (action_button и подобные), и ему в ленте делать нечего.
        if (title.length == 0 && image.length == 0) {
            NSLog(@"[VK2U] пустое вложение вида %@ — пропускаю", kind);
            return nil;
        }

        NSLog(@"[VK2U] незнакомое вложение: %@ — показываю по общим признакам", kind);

        attachment.type = VKAttachmentTypeOther;
        attachment.title = title;
        attachment.previewURL = image;
        attachment.url = VKJsonString(body, @"url");
    }

    return attachment;
}

+ (NSArray *)attachmentsFromJson:(NSArray *)json {
    if (![json isKindOfClass:[NSArray class]] || json.count == 0) return nil;

    NSMutableArray *result = [NSMutableArray array];

    for (NSUInteger i = 0; i < json.count; i++) {
        VKAttachment *attachment = [self attachmentFromJson:VKJsonDictionaryAt(json, i)];
        if (attachment != nil) [result addObject:attachment];
    }

    return result;
}

#pragma mark - Показ

- (NSString *)summary {
    switch (self.type) {
        case VKAttachmentTypePhoto:        return @"Фотография";
        case VKAttachmentTypeVideo:        return @"Видеозапись";
        case VKAttachmentTypeAudio:
            if (self.subtitle.length > 0 && self.title.length > 0) {
                return [NSString stringWithFormat:@"%@ — %@", self.subtitle, self.title];
            }
            return @"Аудиозапись";
        case VKAttachmentTypeAudioMessage: return @"Голосовое сообщение";
        case VKAttachmentTypeDocument:     return self.title.length > 0 ? self.title : @"Документ";
        case VKAttachmentTypeSticker:      return @"Стикер";
        case VKAttachmentTypeLink:         return @"Ссылка";
        case VKAttachmentTypeWall:         return @"Запись со стены";
        case VKAttachmentTypePoll:         return @"Опрос";
        case VKAttachmentTypeGift:         return @"Подарок";

        case VKAttachmentTypeGraffiti:     return @"Граффити";
        case VKAttachmentTypePlaylist:     return @"Подборка музыки";
        case VKAttachmentTypePodcast:      return @"Подкаст";
        case VKAttachmentTypeMarket:       return self.title.length > 0 ? self.title : @"Товар";
        case VKAttachmentTypeMarketAlbum:  return @"Подборка товаров";
        case VKAttachmentTypeAlbum:        return @"Фотоальбом";
        case VKAttachmentTypeStory:        return @"История";
        case VKAttachmentTypeNarrative:    return @"Сюжет";
        case VKAttachmentTypeArticle:      return self.title.length > 0 ? self.title : @"Статья";
        case VKAttachmentTypeNote:         return @"Заметка";
        case VKAttachmentTypePage:         return @"Вики-страница";
        case VKAttachmentTypeEvent:        return @"Встреча";
        case VKAttachmentTypeCall:         return @"Звонок";
        case VKAttachmentTypeMoney:        return self.title.length > 0 ? self.title : @"Перевод";
        case VKAttachmentTypeTextLive:     return @"Трансляция";
        case VKAttachmentTypeCards:        return @"Карточки";
        case VKAttachmentTypeVideoMessage: return @"Видеосообщение";
        case VKAttachmentTypeCurator:      return self.title.length > 0 ? self.title : @"Автор";
        case VKAttachmentTypeAction:       return self.title.length > 0 ? self.title : @"Кнопка";
        case VKAttachmentTypeOther:        return self.title.length > 0 ? self.title : @"Вложение";

        default:                           return @"Вложение";
    }
}

/**
 * Картинкой или строкой.
 *
 * Правило одно: крупно показывается то, ради чего вложение и приложили, —
 * снимок, кадр, обложка статьи, граффити. Всё, у чего картинка
 * вспомогательная (обложка подборки, значок товара в списке), идёт строкой
 * со значком: карточка записи иначе распухает до экрана на каждую мелочь.
 *
 * Решают по этому методу и лента, и переписка — раньше у каждой был свой
 * список видов, и они успели разойтись.
 */
- (BOOL)showsAsPicture {
    if (self.previewURL.length == 0) return NO;

    switch (self.type) {
        case VKAttachmentTypePhoto:
        case VKAttachmentTypeVideo:
        case VKAttachmentTypeGraffiti:
        case VKAttachmentTypeSticker:
        case VKAttachmentTypeStory:
        case VKAttachmentTypeNarrative:
        case VKAttachmentTypeArticle:
        case VKAttachmentTypeAlbum:
        case VKAttachmentTypeCards:
        case VKAttachmentTypeMarket:
        case VKAttachmentTypeMarketAlbum:
        case VKAttachmentTypeVideoMessage:
        case VKAttachmentTypeLink:
            return YES;

        case VKAttachmentTypeDocument:
            // У документа картинка есть только тогда, когда он сам
            // картинка: снимок экрана, gif. Остальные — строкой.
            return YES;

        default:
            return NO;
    }
}

- (BOOL)showsInPhotoGrid {
    if (![self showsAsPicture]) return NO;

    return self.type == VKAttachmentTypePhoto
        || self.type == VKAttachmentTypeGraffiti
        || self.type == VKAttachmentTypeDocument;
}

- (BOOL)showsAsVideoFrame {
    if (![self showsAsPicture]) return NO;

    return self.type == VKAttachmentTypeVideo || self.type == VKAttachmentTypeVideoMessage;
}

- (CGFloat)maximumPictureHeight {
    switch (self.type) {
        case VKAttachmentTypeSticker:      return 140.0;
        case VKAttachmentTypeGraffiti:     return 200.0;
        case VKAttachmentTypeVideoMessage: return 200.0;
        default:                           return 360.0;
    }
}

/// Значок строки вложения. Имена — из набора, перенесённого из VK_4_12
/// (Resources/icons), поэтому здесь только соответствие вида значку.
- (NSString *)iconName {
    switch (self.type) {
        case VKAttachmentTypeAudio:
        case VKAttachmentTypePlaylist:
        case VKAttachmentTypePodcast:      return @"note";

        case VKAttachmentTypeAudioMessage: return @"mic";
        case VKAttachmentTypeVideo:
        case VKAttachmentTypeVideoMessage: return @"film";

        case VKAttachmentTypePhoto:
        case VKAttachmentTypeAlbum:
        case VKAttachmentTypeGraffiti:
        case VKAttachmentTypeStory:
        case VKAttachmentTypeNarrative:    return @"camera";

        case VKAttachmentTypeLink:
        case VKAttachmentTypeArticle:
        case VKAttachmentTypeTextLive:
        case VKAttachmentTypeWall:         return @"news";

        case VKAttachmentTypePoll:         return @"check";
        case VKAttachmentTypeGift:         return @"gift";
        case VKAttachmentTypeMarket:
        case VKAttachmentTypeMarketAlbum:  return @"bookmark";
        case VKAttachmentTypeEvent:        return @"bell";
        case VKAttachmentTypeCall:         return @"person";
        case VKAttachmentTypeCurator:      return @"person";
        case VKAttachmentTypeMoney:        return @"plus";
        case VKAttachmentTypeNote:
        case VKAttachmentTypePage:         return @"edit";
        case VKAttachmentTypeSticker:      return @"smile";
        case VKAttachmentTypeAction:       return @"link";

        default:                           return @"doc";
    }
}

- (NSString *)identifierForSending {
    NSString *kind = nil;

    switch (self.type) {
        case VKAttachmentTypePhoto:       kind = @"photo"; break;
        case VKAttachmentTypeVideo:       kind = @"video"; break;
        case VKAttachmentTypeAudio:       kind = @"audio"; break;
        case VKAttachmentTypeDocument:    kind = @"doc"; break;
        case VKAttachmentTypeWall:        kind = @"wall"; break;
        case VKAttachmentTypeMarket:      kind = @"market"; break;
        case VKAttachmentTypeAlbum:       kind = @"album"; break;
        case VKAttachmentTypePlaylist:    kind = @"audio_playlist"; break;
        case VKAttachmentTypePodcast:     kind = @"podcast"; break;
        case VKAttachmentTypeArticle:     kind = @"article"; break;
        case VKAttachmentTypeNote:        kind = @"note"; break;
        case VKAttachmentTypePage:        kind = @"page"; break;
        case VKAttachmentTypeStory:       kind = @"story"; break;
        default: return nil;
    }

    NSString *identifier = [NSString stringWithFormat:@"%@%lld_%lld",
                            kind, self.ownerId, self.itemId];

    if (self.accessKey.length > 0) {
        identifier = [identifier stringByAppendingFormat:@"_%@", self.accessKey];
    }

    return identifier;
}

@end
