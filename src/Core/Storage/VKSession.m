//
//  VKSession.m
//

#import "VKSession.h"
#import "VKKeychain.h"
#import "VKDevice.h"

#include <stdlib.h>

NSString *const VKSessionChangedNotification = @"VKSessionChanged";

static NSString *const VKKeyToken = @"accessToken";
static NSString *const VKKeyExchange = @"exchangeToken";
static NSString *const VKKeyUserId = @"userId";
static NSString *const VKKeyUserName = @"userName";
static NSString *const VKKeyUserPhoto = @"userPhoto";

@implementation VKSession {
    NSString *_deviceId;
    NSString *_exchangeToken;
}

@synthesize exchangeToken = _exchangeToken;

+ (VKSession *)current {
    static VKSession *session = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ session = [[VKSession alloc] init]; });
    return session;
}

- (id)init {
    self = [super init];
    if (self) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

        _accessToken = [[VKKeychain stringForKey:VKKeyToken] copy];
        _exchangeToken = [[VKKeychain stringForKey:VKKeyExchange] copy];
        _userId = [defaults doubleForKey:VKKeyUserId];
        _userName = [[defaults stringForKey:VKKeyUserName] copy];
        _userPhoto = [[defaults stringForKey:VKKeyUserPhoto] copy];
        // Опознаватель живёт в VKDevice: он же собирает и User-Agent,
        // а держать приметы устройства в двух местах — верный способ
        // однажды разослать разные.
        _deviceId = [[VKDevice identifier] copy];
    }
    return self;
}

/// Номер страницы хранится через double не от хорошей жизни: NSUserDefaults
/// умеет integerForKey:, но на armv7 NSInteger — это 32 бита, а номера
/// страниц во «ВКонтакте» давно за два миллиарда. Double хранит целые
/// до 2^53 точно, и этого хватит.
- (void)setUserId:(long long)userId {
    _userId = userId;
    [[NSUserDefaults standardUserDefaults] setDouble:(double)userId forKey:VKKeyUserId];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)setUserName:(NSString *)userName {
    _userName = [userName copy];
    [[NSUserDefaults standardUserDefaults] setObject:(userName != nil ? userName : @"")
                                              forKey:VKKeyUserName];
}

- (void)setUserPhoto:(NSString *)userPhoto {
    _userPhoto = [userPhoto copy];
    [[NSUserDefaults standardUserDefaults] setObject:(userPhoto != nil ? userPhoto : @"")
                                              forKey:VKKeyUserPhoto];
}

- (void)setAccessToken:(NSString *)accessToken {
    _accessToken = [accessToken copy];
    [VKKeychain setString:accessToken forKey:VKKeyToken];
}

- (NSString *)deviceId {
    return _deviceId;
}

- (void)setExchangeToken:(NSString *)token {
    if (token.length == 0) return;
    if ([token isEqualToString:_exchangeToken]) return;

    _exchangeToken = [token copy];
    [VKKeychain setString:token forKey:VKKeyExchange];
}

/// Подменить токен доступа, не трогая остального: так делает продление.
/// Уведомления о смене сессии здесь нет намеренно — для экранов ничего
/// не изменилось, они продолжают работать с тем же аккаунтом.
- (void)replaceAccessToken:(NSString *)token {
    if (token.length == 0) return;

    _accessToken = [token copy];
    [VKKeychain setString:token forKey:VKKeyToken];
}

- (BOOL)isAuthorized {
    return _accessToken.length > 0 && _userId != 0;
}

- (void)signInWithToken:(NSString *)token userId:(long long)userId {
    self.accessToken = token;
    self.userId = userId;

    NSLog(@"[VK2U] вход выполнен, страница %lld", userId);

    [[NSNotificationCenter defaultCenter] postNotificationName:VKSessionChangedNotification
                                                        object:self];
}

- (void)signOut {
    // Выход бывает заказан сразу несколькими запросами: они уходят
    // пачкой, и протухший токен обнаруживает каждый. Второй выход
    // не просто лишняя строка в журнале — он заново меняет опознаватель
    // устройства и будит все экраны.
    if (_accessToken.length == 0 && _userId == 0) return;

    [VKKeychain removeKey:VKKeyToken];
    [VKKeychain removeKey:VKKeyExchange];
    [VKDevice forgetIdentifier];
    _exchangeToken = nil;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:VKKeyUserId];
    [defaults removeObjectForKey:VKKeyUserName];
    [defaults removeObjectForKey:VKKeyUserPhoto];

    [defaults synchronize];

    _accessToken = nil;
    _userId = 0;
    _userName = nil;
    _userPhoto = nil;
    // Опознаватель устройства меняется вместе с выходом намеренно: следующий
    // вход — это другая сессия, и представляться той же машиной незачем.
    // Сам он рождается заново при первом же обращении к VKDevice.
    _deviceId = [[VKDevice identifier] copy];

    NSLog(@"[VK2U] выход из аккаунта");

    [[NSNotificationCenter defaultCenter] postNotificationName:VKSessionChangedNotification
                                                        object:self];
}

@end
