//
//  VKAlbum.m
//

#import "VKAlbum.h"
#import "VKJson.h"
#import "VKFormat.h"

@implementation VKAlbum

+ (VKAlbum *)albumFromJson:(NSDictionary *)json {
    if (![json isKindOfClass:[NSDictionary class]]) return nil;

    VKAlbum *album = [[VKAlbum alloc] init];

    album.albumId = VKJsonLongLong(json, @"id");
    album.ownerId = VKJsonLongLong(json, @"owner_id");
    album.title = VKJsonString(json, @"title");
    album.size = VKJsonInteger(json, @"size");

    // Обложка приходит то отдельным ключом, то вложенным набором размеров.
    album.thumb = VKJsonString(json, @"thumb_src");

    if (album.thumb == nil) {
        NSArray *sizes = VKJsonArray(json, @"sizes");
        CGFloat best = 0;

        for (NSUInteger i = 0; i < sizes.count; i++) {
            NSDictionary *size = VKJsonDictionaryAt(sizes, i);
            CGFloat width = (CGFloat)VKJsonDouble(size, @"width");
            NSString *url = VKJsonString(size, @"url");

            if (url != nil && width >= 130 && (best == 0 || width < best)) {
                best = width;
                album.thumb = url;
            }
        }
    }

    return album;
}

- (NSString *)sizeText {
    return [NSString stringWithFormat:@"%@ %@", VKFormatCount(self.size),
            VKPlural(self.size, @"фотография", @"фотографии", @"фотографий")];
}

@end
