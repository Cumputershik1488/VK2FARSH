//
//  VKImageLoader.m
//

#import "VKImageLoader.h"
#import "VKHttp.h"

#include <objc/runtime.h>

/// Сколько картинок тянем одновременно. Три — не от скромности: на iPhone 4
/// каждое соединение это своё рукопожатие TLS, и вчетвером они отнимают
/// у списка диалогов больше, чем приносят.
///
/// Важно, что счёт этот только для сети. Картинка, уже лежащая на диске,
/// очередь не занимает вовсе: раньше занимала, и десяток готовых аватарок
/// не мог появиться, пока три медленных узла держали все места.
static const long VKImageParallel = 3;

/// Сколько ждём картинку. Не тридцать секунд, как всё остальное: место
/// в очереди дорого, а недоступные узлы у раздачи ВКонтакте попадаются
/// (в журнале с устройства одно рукопожатие висело полминуты и утянуло
/// за собой всю ленту).
static const NSTimeInterval VKImageTimeout = 12.0;

/// Ключ, под которым в поле изображения запоминается ожидаемый адрес.
static const char *VKImageURLKey = "VKImageURL";

@implementation VKImageLoader

+ (NSCache *)memoryCache {
    static NSCache *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];

        /*
         * Считаем в байтах.
         *
         * На телефоне тридцати двух мегабайт хватает на несколько экранов
         * фотографий, а больше на устройстве эпохи iOS 5 и нет.
         *
         * На планшете картинки просятся крупнее — по ширине экрана
         * (см. VKAttachment pictureWidth), — и каждая в памяти занимает
         * втрое больше. С прежним пределом в кэше умещалось бы с десяток,
         * и прокрутка ленты разбирала бы их заново на каждом обороте.
         * Памяти там тоже больше: у iPad 2 полгигабайта против трети
         * у iPhone 4.
         */
        BOOL pad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);

        cache.totalCostLimit = (pad ? 64 : 32) * 1024 * 1024;
    });
    return cache;
}

+ (dispatch_queue_t)queue {
    static dispatch_queue_t queue = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("ru.computershik.vk2u.images", DISPATCH_QUEUE_CONCURRENT);
    });
    return queue;
}

+ (dispatch_semaphore_t)limiter {
    static dispatch_semaphore_t limiter = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ limiter = dispatch_semaphore_create(VKImageParallel); });
    return limiter;
}

#pragma mark - Кто чего ждёт

/**
 * Одна картинка — одна загрузка, сколько бы её ни просили.
 *
 * В ленте и в списках один и тот же снимок спрашивают по нескольку раз
 * разом: ячейка уехала, вернулась, рядом оказалась запись того же автора.
 * Раньше каждый такой запрос шёл в сеть своим соединением — с рукопожатием,
 * местом в очереди и всем прочим. Теперь первый идёт, остальные ждут его
 * ответа.
 */
+ (NSMutableDictionary *)waiting {
    static NSMutableDictionary *waiting = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ waiting = [[NSMutableDictionary alloc] init]; });
    return waiting;
}

+ (NSLock *)waitingLock {
    static NSLock *lock = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [[NSLock alloc] init]; });
    return lock;
}

/// Записаться в очередь за этой картинкой. NO — за ней уже пошли,
/// и делать ничего не надо.
+ (BOOL)joinQueueFor:(NSString *)key completion:(void (^)(UIImage *image))completion {
    [[self waitingLock] lock];

    NSMutableArray *queue = [[self waiting] objectForKey:key];
    BOOL first = (queue == nil);

    if (first) {
        queue = [NSMutableArray array];
        [[self waiting] setObject:queue forKey:key];
    }

    if (completion != nil) [queue addObject:[completion copy]];

    [[self waitingLock] unlock];
    return first;
}

/// Раздать картинку всем, кто её ждал.
+ (void)handOut:(UIImage *)image forKey:(NSString *)key {
    [[self waitingLock] lock];

    NSArray *queue = [[self waiting] objectForKey:key];
    [[self waiting] removeObjectForKey:key];

    [[self waitingLock] unlock];

    if (queue.count == 0) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        for (NSUInteger i = 0; i < queue.count; i++) {
            void (^block)(UIImage *) = [queue objectAtIndex:i];
            block(image);
        }
    });
}

#pragma mark - Диск

+ (NSString *)cacheFolder {
    static NSString *folder = nil;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        NSArray *places = NSSearchPathForDirectoriesInDomains(
            NSCachesDirectory, NSUserDomainMask, YES);
        if (places.count == 0) return;

        folder = [[places objectAtIndex:0] stringByAppendingPathComponent:@"images"];
        [[NSFileManager defaultManager] createDirectoryAtPath:folder
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
    });

    return folder;
}

/**
 * Что в адресе картинки постоянно, а что меняется от запроса к запросу.
 *
 * От этого зависит, узнает ли кэш вчерашнюю картинку. Адреса у ВКонтакте
 * двух совсем разных видов:
 *
 *   https://sun7-14.vkuserphoto.ru/impg/96ndnLIE…/xl04eb48EcA.jpg
 *       ?size=300x300&quality=95&sign=72cfd289…&c_uniq_tag=…&type=audio
 *
 *   https://iv.okcdn.ru/getVideoPreview
 *       ?id=7155999509211&idx=7&type=39&tkn=7hQH6…&fn=vid_m&c_uniq_tag=…
 *
 * У первого снимок опознаётся именем файла, у второго имени файла нет
 * вовсе: путь у всех превью один и тот же, а сама запись названа
 * в строке запроса. Поэтому берётся и то, и другое: имя файла плюс
 * все поля запроса, кроме заведомо переменных — подписи, метки сеанса,
 * срока годности.
 *
 * Сначала здесь оставлялись только `size` и `type`, и вышло скверно:
 * у всех превью с okcdn ключ получался один и тот же, и в списке
 * все записи показывали обложку той, что загрузилась первой.
 */
static NSString *const VKVolatileKeys = @"sign,c_uniq_tag,u,tkn,cs_key,expires,srcIp,"
                                         "ms,sig,ct,urls,clientType,appId,zs,pr,srcAg,"
                                         "subId,hash,ava,as";

+ (NSString *)stableKeyForURL:(NSString *)urlString {
    NSURL *url = [NSURL URLWithString:urlString];

    NSString *name = [url lastPathComponent];
    if (name.length == 0) name = url.path;
    if (name.length == 0) return urlString;

    NSArray *volatiles = [VKVolatileKeys componentsSeparatedByString:@","];
    NSMutableArray *kept = [NSMutableArray array];

    for (NSString *pair in [url.query componentsSeparatedByString:@"&"]) {
        NSRange equals = [pair rangeOfString:@"="];
        if (equals.location == NSNotFound) continue;

        NSString *key = [pair substringToIndex:equals.location];
        if ([volatiles containsObject:key]) continue;

        [kept addObject:pair];
    }

    // Порядок полей в адресе сервер вправе менять — ключ от этого
    // меняться не должен.
    [kept sortUsingSelector:@selector(compare:)];

    return kept.count > 0
        ? [NSString stringWithFormat:@"%@?%@", name, [kept componentsJoinedByString:@"&"]]
        : name;
}

/**
 * Имя файла в кэше — свёртка от постоянной части адреса.
 *
 * Годится простая: это кэш, а не хранилище, и столкновение означает
 * всего лишь одну перезагруженную картинку.
 */
+ (NSString *)fileNameForURL:(NSString *)urlString {
    unsigned long long hash = 1469598103934665603ULL;   // FNV-1a, 64 бита
    const char *bytes = [[self stableKeyForURL:urlString] UTF8String];

    for (NSUInteger i = 0; bytes != NULL && bytes[i] != 0; i++) {
        hash ^= (unsigned char)bytes[i];
        hash *= 1099511628211ULL;
    }

    return [NSString stringWithFormat:@"%016llx", hash];
}

+ (NSString *)pathForURL:(NSString *)urlString {
    NSString *folder = [self cacheFolder];
    if (folder == nil) return nil;
    return [folder stringByAppendingPathComponent:[self fileNameForURL:urlString]];
}

#pragma mark - Чтение

+ (UIImage *)cachedImageForURL:(NSString *)urlString {
    if (urlString.length == 0) return nil;
    return [[self memoryCache] objectForKey:[self stableKeyForURL:urlString]];
}

+ (void)rememberImage:(UIImage *)image forURL:(NSString *)urlString {
    if (image == nil || urlString.length == 0) return;

    NSUInteger cost = (NSUInteger)(image.size.width * image.size.height * 4.0);

    // Ключ в памяти — та же постоянная часть, что и на диске: иначе
    // один и тот же снимок лежал бы в памяти дважды под разными адресами.
    [[self memoryCache] setObject:image forKey:[self stableKeyForURL:urlString] cost:cost];
}

/**
 * Разобрать картинку здесь и сейчас, а не при первой отрисовке.
 *
 * UIImage откладывает разбор до рисования, и тогда он случается
 * на главной очереди — прокрутка дёргается ровно на тех ячейках,
 * где появляется новая аватарка.
 *
 * Заодно уменьшаем то, что заведомо больше экрана: снимок в полторы
 * тысячи точек шириной на iPhone 4 показывается в триста двадцать,
 * а памяти занимает как двадцать таких же и на каждом кадре прокрутки
 * пересчитывается заново.
 */
+ (UIImage *)decoded:(NSData *)data {
    UIImage *image = [UIImage imageWithData:data];
    if (image == nil) return nil;

    CGSize size = image.size;
    if (size.width <= 0 || size.height <= 0) return nil;

    CGSize screen = [UIScreen mainScreen].bounds.size;
    CGFloat scale = [[UIScreen mainScreen] respondsToSelector:@selector(scale)]
        ? [UIScreen mainScreen].scale : 1.0;

    CGFloat limit = MAX(screen.width, screen.height) * scale;

    if (size.width > limit) {
        CGFloat ratio = limit / size.width;
        size = CGSizeMake(limit, floorf(size.height * ratio));
    }

    // Рисование и есть разбор: без него картинка осталась бы сжатой
    // в памяти до первой отрисовки.
    UIGraphicsBeginImageContextWithOptions(size, NO, 1.0);
    [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
    UIImage *ready = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return ready != nil ? ready : image;
}

+ (void)loadURL:(NSString *)urlString completion:(void (^)(UIImage *image))completion {
    if (urlString.length == 0) {
        if (completion) completion(nil);
        return;
    }

    UIImage *ready = [self cachedImageForURL:urlString];
    if (ready != nil) {
        if (completion) completion(ready);
        return;
    }

    NSString *key = [self stableKeyForURL:urlString];

    // За этой картинкой уже пошли — просто встанем в очередь за ответом.
    if (![self joinQueueFor:key completion:completion]) return;

    dispatch_async([self queue], ^{
        NSString *path = [self pathForURL:urlString];
        NSData *data = path != nil ? [NSData dataWithContentsOfFile:path] : nil;

        // Место в очереди занимает только сеть: то, что уже на диске,
        // читается сразу и никого не ждёт.
        if (data.length == 0) {
            dispatch_semaphore_wait([self limiter], DISPATCH_TIME_FOREVER);

            // Пока ждали очереди, картинку мог принести сосед.
            UIImage *meanwhile = [self cachedImageForURL:urlString];

            if (meanwhile == nil) {
                data = [VKHttp dataWithContentsOfURLString:urlString timeout:VKImageTimeout];
                if (data.length > 0 && path != nil) [data writeToFile:path atomically:YES];
            }

            dispatch_semaphore_signal([self limiter]);

            if (meanwhile != nil) {
                [self handOut:meanwhile forKey:key];
                return;
            }
        }

        UIImage *image = data.length > 0 ? [self decoded:data] : nil;

        if (image != nil) [self rememberImage:image forURL:urlString];

        [self handOut:image forKey:key];
    });
}

+ (void)loadURL:(NSString *)urlString
      intoImage:(UIImageView *)view
    placeholder:(UIImage *)placeholder {
    if (view == nil) return;

    // Запоминаем, чего ждёт это поле: пока картинка идёт, ячейка может
    // уехать вверх и достаться другому человеку.
    objc_setAssociatedObject(view, VKImageURLKey, urlString, OBJC_ASSOCIATION_COPY_NONATOMIC);

    UIImage *ready = [self cachedImageForURL:urlString];
    if (ready != nil) {
        view.image = ready;
        return;
    }

    view.image = placeholder;

    if (urlString.length == 0) return;

    [self loadURL:urlString completion:^(UIImage *image) {
        if (image == nil) return;

        NSString *expected = objc_getAssociatedObject(view, VKImageURLKey);
        if (![expected isEqualToString:urlString]) return;

        view.image = image;

        // Появление аватарки без перехода выглядит рывком, особенно когда
        // их приходит десяток разом.
        CATransition *fade = [CATransition animation];
        fade.duration = 0.18;
        fade.type = kCATransitionFade;
        [view.layer addAnimation:fade forKey:nil];
    }];
}

#pragma mark - Уборка

+ (unsigned long long)diskCacheSize {
    NSString *folder = [self cacheFolder];
    if (folder == nil) return 0;

    NSFileManager *files = [NSFileManager defaultManager];
    NSArray *names = [files contentsOfDirectoryAtPath:folder error:NULL];
    unsigned long long total = 0;

    for (NSString *name in names) {
        NSString *path = [folder stringByAppendingPathComponent:name];
        NSDictionary *attributes = [files attributesOfItemAtPath:path error:NULL];
        total += [[attributes objectForKey:NSFileSize] unsignedLongLongValue];
    }

    return total;
}

+ (void)clearCache {
    [[self memoryCache] removeAllObjects];

    NSString *folder = [self cacheFolder];
    if (folder == nil) return;

    NSFileManager *files = [NSFileManager defaultManager];
    NSArray *names = [files contentsOfDirectoryAtPath:folder error:NULL];

    for (NSString *name in names) {
        [files removeItemAtPath:[folder stringByAppendingPathComponent:name] error:NULL];
    }
}

@end
