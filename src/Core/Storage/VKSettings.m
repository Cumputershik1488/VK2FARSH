//
//  VKSettings.m
//

#import "VKSettings.h"

static NSString *const VKKeyInsecureTls = @"insecureTls";
static NSString *const VKKeyCommunityChats = @"showCommunityChats";
static NSString *const VKKeyAutoImages = @"loadImages";
static NSString *const VKKeyMarkAsRead = @"markAsRead";
static NSString *const VKKeySkeuomorphic = @"skeuomorphic";
static NSString *const VKKeyQrTemplate = @"qrLinkTemplate";
static NSString *const VKKeyVideoQuality = @"videoQuality";

@implementation VKSettings

+ (NSUserDefaults *)storage {
    return [NSUserDefaults standardUserDefaults];
}

/// Значение с умолчанием: registerDefaults пришлось бы звать до первого
/// обращения из любого места, а тут всё в одной строке.
+ (BOOL)flag:(NSString *)key otherwise:(BOOL)fallback {
    id value = [[self storage] objectForKey:key];
    return value != nil ? [value boolValue] : fallback;
}

+ (void)setFlag:(BOOL)value forKey:(NSString *)key {
    [[self storage] setBool:value forKey:key];
    [[self storage] synchronize];
}

+ (BOOL)insecureTlsAllowed { return [self flag:VKKeyInsecureTls otherwise:NO]; }
+ (void)setInsecureTlsAllowed:(BOOL)allowed { [self setFlag:allowed forKey:VKKeyInsecureTls]; }

+ (BOOL)showCommunityChats { return [self flag:VKKeyCommunityChats otherwise:YES]; }
+ (void)setShowCommunityChats:(BOOL)show { [self setFlag:show forKey:VKKeyCommunityChats]; }

+ (BOOL)loadImagesAutomatically { return [self flag:VKKeyAutoImages otherwise:YES]; }
+ (void)setLoadImagesAutomatically:(BOOL)load { [self setFlag:load forKey:VKKeyAutoImages]; }

+ (BOOL)markAsRead { return [self flag:VKKeyMarkAsRead otherwise:YES]; }
+ (void)setMarkAsRead:(BOOL)mark { [self setFlag:mark forKey:VKKeyMarkAsRead]; }

// По умолчанию выключено: кто ставит обновление, должен увидеть то же
// приложение, что и вчера, а не другое.
+ (BOOL)skeuomorphic { return [self flag:VKKeySkeuomorphic otherwise:NO]; }
+ (void)setSkeuomorphic:(BOOL)on { [self setFlag:on forKey:VKKeySkeuomorphic]; }

#pragma mark - Качество видео

+ (NSInteger)videoQuality {
    NSInteger saved = [[self storage] integerForKey:VKKeyVideoQuality];

    // 480p — умолчание: на экранах этих устройств разницы с 720p почти
    // нет, а весит оно вдвое меньше и начинается заметно быстрее.
    // Ноль достаётся и тем, кто успел выбрать «спрашивать» в прошлой
    // сборке, — этого выбора больше нет.
    if (saved <= 0) return 480;

    return saved;
}

+ (void)setVideoQuality:(NSInteger)quality {
    [[self storage] setInteger:quality forKey:VKKeyVideoQuality];
    [[self storage] synchronize];
}

+ (NSString *)nameForVideoQuality:(NSInteger)quality {
    return [NSString stringWithFormat:@"%ldp", (long)quality];
}

+ (NSArray *)videoQualities {
    return [NSArray arrayWithObjects:
            [NSNumber numberWithInteger:144],
            [NSNumber numberWithInteger:240],
            [NSNumber numberWithInteger:360],
            [NSNumber numberWithInteger:480],
            [NSNumber numberWithInteger:720],
            [NSNumber numberWithInteger:1080],
            nil];
}

#pragma mark - QR-код

+ (NSString *)defaultQrLinkTemplate {
    // Тот же вид, в котором ссылку присылает сам сервер (поле auth_url
    // в ответе auth.getAuthCode). Используется, только если сервер её
    // не прислал, — см. VKSettings.h.
    return @"https://qr.vk.ru/ca?q=%@";
}

+ (NSString *)qrLinkTemplate {
    NSString *saved = [[self storage] stringForKey:VKKeyQrTemplate];
    if (saved.length == 0) return [self defaultQrLinkTemplate];
    return saved;
}

+ (void)setQrLinkTemplate:(NSString *)template {
    if (template.length == 0) {
        [[self storage] removeObjectForKey:VKKeyQrTemplate];
    } else {
        [[self storage] setObject:template forKey:VKKeyQrTemplate];
    }
    [[self storage] synchronize];
}

+ (NSString *)qrLinkForAuthCode:(NSString *)code {
    NSString *template = [self qrLinkTemplate];

    // Шаблон правит человек, и в нём может не оказаться места для кода.
    // Тогда код просто дописывается в конец: пусть лучше выйдет странная
    // ссылка, чем приложение упадёт на stringWithFormat: без аргумента.
    if ([template rangeOfString:@"%@"].location == NSNotFound) {
        return [template stringByAppendingString:code != nil ? code : @""];
    }

    return [NSString stringWithFormat:template, code != nil ? code : @""];
}

#pragma mark - Прокси для отладки

+ (NSString *)proxyHost {
    NSString *host = [[NSUserDefaults standardUserDefaults] stringForKey:@"proxyHost"];
    return [host stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

+ (void)setProxyHost:(NSString *)host {
    [[NSUserDefaults standardUserDefaults] setObject:(host != nil ? host : @"")
                                              forKey:@"proxyHost"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (NSInteger)proxyPort {
    NSInteger port = [[NSUserDefaults standardUserDefaults] integerForKey:@"proxyPort"];

    // 8888 — порт Charles по умолчанию: чаще всего менять его не придётся.
    return port > 0 ? port : 8888;
}

+ (void)setProxyPort:(NSInteger)port {
    [[NSUserDefaults standardUserDefaults] setInteger:port forKey:@"proxyPort"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@end
