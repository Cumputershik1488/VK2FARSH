//
//  VKDevice.m
//

#import "VKDevice.h"
#import "VKKeychain.h"

#import <UIKit/UIKit.h>
#import <sys/sysctl.h>

/// Где лежит опознаватель. В связке ключей, а не в настройках: связка
/// переживает удаление приложения, и после переустановки устройство
/// остаётся для сервера тем же самым — а новый опознаватель он принял бы
/// за новое устройство и мог бы попросить подтверждение входа заново.
static NSString *const VKDeviceKey = @"deviceId";

/// Версия клиента, которым приложение представляется. Взята из дампа
/// настоящего приложения для Android — см. VKDevice.h о том, почему
/// система здесь остаётся андроидной.
static NSString *const VKDeviceClient = @"VKAndroidApp/8.183-54468";
static NSString *const VKDeviceSystem = @"Android 11; SDK 30";

@implementation VKDevice

#pragma mark - Опознаватель

/// Помним найденное, но не через dispatch_once: опознаватель меняется
/// при выходе из аккаунта, а однажды выполненный dispatch_once навсегда
/// отдавал бы старое значение до перезапуска.
static NSString *gIdentifier = nil;

+ (NSString *)identifier {
    @synchronized(self) {
        if (gIdentifier.length > 0) return gIdentifier;

        gIdentifier = [[VKKeychain stringForKey:VKDeviceKey] copy];

        // Прежние сборки хранили его в настройках — переносим, чтобы
        // у тех, кто уже вошёл, опознаватель не сменился.
        if (gIdentifier.length == 0) {
            NSString *old = [[NSUserDefaults standardUserDefaults] stringForKey:VKDeviceKey];

            if (old.length > 0) {
                gIdentifier = [old copy];
                [VKKeychain setString:old forKey:VKDeviceKey];
            }
        }

        if (gIdentifier.length == 0) gIdentifier = [[self make] copy];

        return gIdentifier;
    }
}

/**
 * Новый опознаватель.
 *
 * arc4random_buf, а не arc4random по байту: он берёт случайность
 * у системы одним вызовом и не требует засева. Вид — как у клиента
 * для Android: шестнадцать шестнадцатеричных знаков, двоеточие,
 * ещё тридцать два.
 */
+ (NSString *)make {
    uint8_t bytes[24];
    arc4random_buf(bytes, sizeof(bytes));

    NSMutableString *identifier = [NSMutableString string];

    for (int i = 0; i < 8; i++)  [identifier appendFormat:@"%02x", bytes[i]];
    [identifier appendString:@":"];
    for (int i = 8; i < 24; i++) [identifier appendFormat:@"%02x", bytes[i]];

    [VKKeychain setString:identifier forKey:VKDeviceKey];

    return identifier;
}

+ (void)forgetIdentifier {
    @synchronized(self) {
        gIdentifier = nil;

        [VKKeychain removeKey:VKDeviceKey];
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:VKDeviceKey];
    }
}

#pragma mark - Модель

/// Машинное имя устройства: iPad2,1, iPhone4,1 и подобные.
+ (NSString *)machine {
    size_t size = 0;
    if (sysctlbyname("hw.machine", NULL, &size, NULL, 0) != 0 || size == 0) return nil;

    char *value = malloc(size);
    if (value == NULL) return nil;

    NSString *machine = nil;

    if (sysctlbyname("hw.machine", value, &size, NULL, 0) == 0) {
        machine = [NSString stringWithUTF8String:value];
    }

    free(value);
    return machine;
}

/**
 * Человеческое имя модели.
 *
 * Разобраны те устройства, на которых это приложение вообще способно
 * запуститься, — то есть по iPhone 6s и iPad Air 2 включительно.
 * Всё, что новее, увидит своё машинное имя: оно тоже уникально
 * и ничуть не хуже для того, ради чего эта строка и нужна.
 */
+ (NSString *)model {
    static NSString *name = nil;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        NSString *machine = [self machine];
        if (machine.length == 0) machine = @"iPhone";

        NSDictionary *known = [NSDictionary dictionaryWithObjectsAndKeys:
            @"iPhone 3GS",      @"iPhone2,1",
            @"iPhone 4",        @"iPhone3,1",
            @"iPhone 4",        @"iPhone3,2",
            @"iPhone 4",        @"iPhone3,3",
            @"iPhone 4S",       @"iPhone4,1",
            @"iPhone 5",        @"iPhone5,1",
            @"iPhone 5",        @"iPhone5,2",
            @"iPhone 5c",       @"iPhone5,3",
            @"iPhone 5c",       @"iPhone5,4",
            @"iPhone 5s",       @"iPhone6,1",
            @"iPhone 5s",       @"iPhone6,2",
            @"iPhone 6",        @"iPhone7,2",
            @"iPhone 6 Plus",   @"iPhone7,1",
            @"iPhone 6s",       @"iPhone8,1",
            @"iPhone 6s Plus",  @"iPhone8,2",
            @"iPhone SE",       @"iPhone8,4",

            @"iPod touch 3",    @"iPod3,1",
            @"iPod touch 4",    @"iPod4,1",
            @"iPod touch 5",    @"iPod5,1",
            @"iPod touch 6",    @"iPod7,1",

            @"iPad",            @"iPad1,1",
            @"iPad 2",          @"iPad2,1",
            @"iPad 2",          @"iPad2,2",
            @"iPad 2",          @"iPad2,3",
            @"iPad 2",          @"iPad2,4",
            @"iPad mini",       @"iPad2,5",
            @"iPad mini",       @"iPad2,6",
            @"iPad mini",       @"iPad2,7",
            @"iPad 3",          @"iPad3,1",
            @"iPad 3",          @"iPad3,2",
            @"iPad 3",          @"iPad3,3",
            @"iPad 4",          @"iPad3,4",
            @"iPad 4",          @"iPad3,5",
            @"iPad 4",          @"iPad3,6",
            @"iPad Air",        @"iPad4,1",
            @"iPad Air",        @"iPad4,2",
            @"iPad Air",        @"iPad4,3",
            @"iPad mini 2",     @"iPad4,4",
            @"iPad mini 2",     @"iPad4,5",
            @"iPad mini 2",     @"iPad4,6",
            @"iPad mini 3",     @"iPad4,7",
            @"iPad mini 3",     @"iPad4,8",
            @"iPad mini 3",     @"iPad4,9",
            @"iPad mini 4",     @"iPad5,1",
            @"iPad mini 4",     @"iPad5,2",
            @"iPad Air 2",      @"iPad5,3",
            @"iPad Air 2",      @"iPad5,4",
            nil];

        NSString *found = [known objectForKey:machine];
        name = [(found != nil ? found : machine) copy];
    });

    return name;
}

#pragma mark - User-Agent

+ (NSString *)userAgent {
    static NSString *agent = nil;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        // Размер экрана в точках устройства, большая сторона впереди —
        // так он и записан у клиента для Android.
        CGSize screen = [UIScreen mainScreen].bounds.size;

        CGFloat scale = 1.0;
        if ([[UIScreen mainScreen] respondsToSelector:@selector(scale)]) {
            scale = [UIScreen mainScreen].scale;
        }

        NSInteger width = (NSInteger)(screen.width * scale);
        NSInteger height = (NSInteger)(screen.height * scale);

        NSInteger longer = MAX(width, height);
        NSInteger shorter = MIN(width, height);

        // Набор команд пишем в андроидных именах, но по правде: на iPad 2
        // это armeabi-v7a, на iPhone 5s и новее — arm64-v8a.
        NSString *architecture = (sizeof(void *) == 8) ? @"arm64-v8a" : @"armeabi-v7a";

        agent = [[NSString stringWithFormat:@"%@ (%@; %@; Apple; %@; ru; %ldx%ld)",
                  VKDeviceClient, VKDeviceSystem, architecture, [self model],
                  (long)longer, (long)shorter] copy];
    });

    return agent;
}

@end
