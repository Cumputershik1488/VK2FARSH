//
//  VKCovers.m
//

#import "VKCovers.h"
#import "VKAttachment.h"
#import "VKHttp.h"
#import "VKJson.h"
#import "VKImageLoader.h"

#import <objc/runtime.h>

/// Ключ приложения Genius для Android. Не наш и не секретный: он лежит
/// открытым текстом в каждом запросе этого приложения (см. дамп vkk1.har)
/// и одинаков у всех установок.
static NSString *const VKGeniusToken =
    @"ZTejoT_ojOEasIkT9WrMBhBQOz6eYKK5QULCMECmOhvwqjRZ6WbpamFe3geHnvp3";

static NSString *const VKGeniusAgent =
    @"Genius/5.20.2 (Android; Android 13; Google Pixel 4 XL)";

/// Где лежат найденные адреса. Пустая строка в значении означает «искали,
/// не нашли»: без такой отметки ненайденное искалось бы снова и снова.
static NSString *const VKCoversStore = @"coversByTrack";

@implementation VKCovers

+ (dispatch_queue_t)queue {
    static dispatch_queue_t queue = NULL;
    static dispatch_once_t once;

    // Очередь последовательная: Genius отвечает отказом на десяток
    // одновременных запросов, а список музыки прокручивают быстро —
    // без очереди туда улетело бы по запросу на каждую ячейку разом.
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("ru.computershik.vk2u.covers", NULL);
    });

    return queue;
}

#pragma mark - Память о найденном

+ (NSString *)keyForTrack:(VKAttachment *)track {
    NSString *artist = track.subtitle != nil ? track.subtitle : @"";
    NSString *title = track.title != nil ? track.title : @"";

    return [[NSString stringWithFormat:@"%@ — %@", artist, title] lowercaseString];
}

+ (NSString *)rememberedFor:(NSString *)key {
    NSDictionary *store = [[NSUserDefaults standardUserDefaults] objectForKey:VKCoversStore];
    if (![store isKindOfClass:[NSDictionary class]]) return nil;

    return [store objectForKey:key];
}

+ (void)remember:(NSString *)address for:(NSString *)key {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    NSDictionary *stored = [defaults objectForKey:VKCoversStore];
    NSMutableDictionary *store = [stored isKindOfClass:[NSDictionary class]]
        ? [stored mutableCopy] : [NSMutableDictionary dictionary];

    [store setObject:(address != nil ? address : @"") forKey:key];
    [defaults setObject:store forKey:VKCoversStore];
}

#pragma mark - Запрос к Genius

/**
 * Строка поиска.
 *
 * Названия у ВКонтакте разукрашены: «Amadeus [Steins;Gate 0 (VN) OP]»,
 * «Окна (feat. Макс Лоренс)», «Песня (Remastered 2011)». Genius ищет
 * по словам, и такие хвосты уводят его к другим песням или в пустоту,
 * поэтому скобки вместе с содержимым отрезаются.
 */
+ (NSString *)queryForTrack:(VKAttachment *)track {
    NSMutableString *title = [NSMutableString stringWithString:
                              track.title != nil ? track.title : @""];

    NSArray *openers = [NSArray arrayWithObjects:@"(", @"[", nil];
    NSArray *closers = [NSArray arrayWithObjects:@")", @"]", nil];

    for (NSUInteger i = 0; i < openers.count; i++) {
        NSString *opener = [openers objectAtIndex:i];
        NSString *closer = [closers objectAtIndex:i];

        while (1) {
            NSRange from = [title rangeOfString:opener];
            if (from.location == NSNotFound) break;

            NSRange rest = NSMakeRange(from.location, title.length - from.location);
            NSRange to = [title rangeOfString:closer options:0 range:rest];

            NSUInteger end = (to.location != NSNotFound)
                ? to.location + to.length : title.length;

            [title deleteCharactersInRange:NSMakeRange(from.location, end - from.location)];
        }
    }

    NSString *artist = track.subtitle != nil ? track.subtitle : @"";
    NSString *clean = [title stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    return [NSString stringWithFormat:@"%@ %@", artist, clean];
}

/// Синхронный поиск. Звать только с фоновой очереди.
+ (NSString *)searchGenius:(NSString *)query {
    NSString *address = [NSString stringWithFormat:
        @"https://api.genius.com/search/songs?q=%@&from_background=0&page=1",
        [VKHttp escape:query]];

    NSURL *url = [NSURL URLWithString:address];
    if (url == nil) return nil;

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];

    // Заголовки — те же, что у приложения Genius. Без них сервер отвечает
    // отказом 403: проверено, это не суеверие.
    [request setValue:[@"Bearer " stringByAppendingString:VKGeniusToken]
   forHTTPHeaderField:@"Authorization"];
    [request setValue:VKGeniusAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"5.20.2" forHTTPHeaderField:@"X-Genius-Android-Version"];
    [request setValue:@"true" forHTTPHeaderField:@"X-Genius-Logged-Out"];
    [request setValue:@"0" forHTTPHeaderField:@"X-Genius-App-Background-Request"];

    NSHTTPURLResponse *response = nil;
    NSError *error = nil;
    NSData *data = [VKHttp sendSynchronousRequest:request response:&response error:&error];

    if (data.length == 0) {
        NSLog(@"[VK2U/обложки] Genius молчит: %@", error.localizedDescription);
        return nil;
    }
    if (response.statusCode != 200) {
        NSLog(@"[VK2U/обложки] Genius ответил кодом %ld", (long)response.statusCode);
        return nil;
    }

    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![json isKindOfClass:[NSDictionary class]]) return nil;

    NSDictionary *answer = VKJsonDictionary(json, @"response");

    // /search/songs отвечает разделами, в каждом — свои совпадения.
    NSArray *hits = VKJsonArray(answer, @"hits");

    if (hits.count == 0) {
        NSArray *sections = VKJsonArray(answer, @"sections");
        NSDictionary *first = VKJsonDictionaryAt(sections, 0);
        hits = VKJsonArray(first, @"hits");
    }

    NSDictionary *hit = VKJsonDictionaryAt(hits, 0);
    NSDictionary *song = VKJsonDictionary(hit, @"result");

    NSString *small = VKJsonString(song, @"song_art_image_thumbnail_url");
    if (small.length == 0) small = VKJsonString(song, @"header_image_thumbnail_url");

    NSString *large = VKJsonString(song, @"song_art_image_url");
    if (large.length == 0) large = small;

    if (small.length == 0) return nil;

    // Обе величины хранятся одной строкой через пробел: так они и
    // запоминаются, и достаются вместе — искать дважды одну и ту же песню
    // ради второго размера незачем.
    return [NSString stringWithFormat:@"%@ %@", small, large];
}

#pragma mark - Наружу

/// Разбор пары «маленькая крупная» из памяти.
+ (NSString *)part:(NSUInteger)index of:(NSString *)pair {
    if (pair.length == 0) return nil;

    NSArray *both = [pair componentsSeparatedByString:@" "];
    if (index < both.count) return [both objectAtIndex:index];

    return [both objectAtIndex:0];
}

+ (void)findCoverForTrack:(VKAttachment *)track
               completion:(void (^)(NSString *address))completion {
    if (track == nil) {
        if (completion != NULL) completion(nil);
        return;
    }

    if (track.previewURL.length > 0) {
        if (completion != NULL) completion(track.previewURL);
        return;
    }

    NSString *key = [self keyForTrack:track];
    NSString *remembered = [self rememberedFor:key];

    if (remembered != nil) {
        NSString *found = [self part:0 of:remembered];

        if (found != nil) {
            track.previewURL = found;
            track.coverURL = [self part:1 of:remembered];
        }

        if (completion != NULL) completion(found);
        return;
    }

    NSString *query = [self queryForTrack:track];

    dispatch_async([self queue], ^{
        // Пока запрос стоял в очереди, обложку мог найти кто-то другой:
        // одна и та же песня попадается и в списке, и в полосе плеера.
        NSString *again = [self rememberedFor:key];

        NSString *found = (again != nil)
            ? (again.length > 0 ? again : nil) : [self searchGenius:query];

        if (again == nil) [self remember:found for:key];

        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *small = [self part:0 of:found];

            if (small != nil && track.previewURL.length == 0) {
                track.previewURL = small;
                track.coverURL = [self part:1 of:found];
            }

            if (completion != NULL) completion(small);
        });
    });
}

+ (void)loadLargeCoverForTrack:(VKAttachment *)track
                     intoImage:(UIImageView *)view
                   placeholder:(UIImage *)placeholder {
    if (view == nil) return;

    if (track.coverURL.length > 0) {
        [VKImageLoader loadURL:track.coverURL intoImage:view placeholder:placeholder];
        return;
    }

    // Крупной ещё нет — покажем маленькую, а как найдётся крупная,
    // она её и заменит. Пустой квадрат вместо обложки хуже размытой.
    [self loadCoverForTrack:track intoImage:view placeholder:placeholder];

    [self findCoverForTrack:track completion:^(NSString *address) {
        if (track.coverURL.length == 0) return;

        [VKImageLoader loadURL:track.coverURL intoImage:view placeholder:placeholder];
    }];
}

+ (void)loadCoverForTrack:(VKAttachment *)track
                intoImage:(UIImageView *)view
              placeholder:(UIImage *)placeholder {
    if (view == nil) return;

    if (track.previewURL.length > 0) {
        [VKImageLoader loadURL:track.previewURL intoImage:view placeholder:placeholder];
        return;
    }

    view.image = placeholder;

    // Поле может быть в ячейке, которую к моменту ответа переиспользуют
    // под другую песню. Отметка на самом поле — тот же приём, что
    // в VKImageLoader: ставим картинку, только если песня не сменилась.
    NSString *key = [self keyForTrack:track];
    objc_setAssociatedObject(view, @selector(loadCoverForTrack:intoImage:placeholder:),
                             key, OBJC_ASSOCIATION_COPY_NONATOMIC);

    [self findCoverForTrack:track completion:^(NSString *address) {
        if (address.length == 0) return;

        NSString *current = objc_getAssociatedObject(
            view, @selector(loadCoverForTrack:intoImage:placeholder:));

        if (![current isEqualToString:key]) return;

        [VKImageLoader loadURL:address intoImage:view placeholder:placeholder];
    }];
}

@end
