//
//  VKUser.m
//

#import "VKUser.h"
#import "VKJson.h"
#import "VKFormat.h"

@implementation VKUser

+ (VKUser *)userFromJson:(NSDictionary *)json {
    if (![json isKindOfClass:[NSDictionary class]]) return nil;

    VKUser *user = [[VKUser alloc] init];

    user.userId = VKJsonLongLong(json, @"id");
    if (user.userId == 0) user.userId = VKJsonLongLong(json, @"user_id");

    user.isCommunity = NO;
    user.firstName = VKJsonString(json, @"first_name");
    user.lastName = VKJsonString(json, @"last_name");
    user.domain = VKJsonString(json, @"domain");
    user.status = VKJsonString(json, @"status");

    // Аватарка приходит под разными ключами, смотря что просили полем fields.
    // Берём лучшее из того, что есть.
    user.photo = VKJsonString(json, @"photo_100");
    if (user.photo == nil) user.photo = VKJsonString(json, @"photo_50");

    user.photoBig = VKJsonString(json, @"photo_200");
    if (user.photoBig == nil) user.photoBig = VKJsonString(json, @"photo_200_orig");
    if (user.photoBig == nil) user.photoBig = VKJsonString(json, @"photo_max_orig");
    if (user.photoBig == nil) user.photoBig = user.photo;

    user.online = VKJsonBool(json, @"online");
    user.onlineMobile = VKJsonBool(json, @"online_mobile");
    user.onlineApp = VKJsonInteger(json, @"online_app");
    user.sex = VKJsonInteger(json, @"sex");
    user.friendStatus = VKJsonInteger(json, @"friend_status");
    user.isFriend = user.friendStatus == 3 || VKJsonBool(json, @"is_friend");
    if (user.isFriend) user.friendStatus = 3;

    NSDictionary *city = VKJsonDictionary(json, @"city");
    user.city = VKJsonString(city, @"title");

    NSDictionary *lastSeen = VKJsonDictionary(json, @"last_seen");
    user.lastSeen = VKJsonDouble(lastSeen, @"time");
    if (user.onlineApp == 0) user.onlineApp = VKJsonInteger(lastSeen, @"platform");

    NSDictionary *counters = VKJsonDictionary(json, @"counters");
    user.friendsCount = VKJsonInteger(counters, @"friends");
    user.followersCount = VKJsonInteger(counters, @"followers");
    user.photosCount = VKJsonInteger(counters, @"photos");
    user.videosCount = VKJsonInteger(counters, @"videos");
    user.audiosCount = VKJsonInteger(counters, @"audios");
    user.groupsCount = VKJsonInteger(counters, @"groups");

    // Поле counters ВКонтакте отдаёт только про своего хозяина: на чужой
    // странице оно приходит пустым, и плитки с числами показывать нечем.
    // Это не наша ошибка и не повод их подделывать — плитка без числа
    // просто не рисуется.

    if (user.followersCount == 0) user.followersCount = VKJsonInteger(json, @"followers_count");

    return user;
}

+ (VKUser *)communityFromJson:(NSDictionary *)json {
    if (![json isKindOfClass:[NSDictionary class]]) return nil;

    VKUser *group = [[VKUser alloc] init];

    // Номер сообщества всегда отрицательный: так его отличают от человека
    // везде — и в списке диалогов, и в авторстве записи, и в адресе стены.
    long long identifier = VKJsonLongLong(json, @"id");
    group.userId = identifier > 0 ? -identifier : identifier;

    group.isCommunity = YES;
    group.firstName = VKJsonString(json, @"name");
    group.lastName = @"";
    group.domain = VKJsonString(json, @"screen_name");
    group.status = VKJsonString(json, @"status");

    group.photo = VKJsonString(json, @"photo_100");
    if (group.photo == nil) group.photo = VKJsonString(json, @"photo_50");

    group.photoBig = VKJsonString(json, @"photo_200");
    if (group.photoBig == nil) group.photoBig = group.photo;

    group.followersCount = VKJsonInteger(json, @"members_count");
    group.videosCount = VKJsonInteger(VKJsonDictionary(json, @"counters"), @"videos");
    group.photosCount = VKJsonInteger(VKJsonDictionary(json, @"counters"), @"photos");
    group.audiosCount = VKJsonInteger(VKJsonDictionary(json, @"counters"), @"audios");
    group.isMember = VKJsonInteger(json, @"is_member") > 0;

    // can_message приходит не всегда: у групп его нет вовсе, и тогда писать
    // сообществу можно — запрет выражается нулём, а не отсутствием поля.
    id allowed = [json objectForKey:@"can_message"];
    group.canMessage = (allowed == nil) || VKJsonInteger(json, @"can_message") > 0;

    NSInteger type = 0;
    NSString *kind = VKJsonString(json, @"type");

    if ([kind isEqualToString:@"page"]) type = 1;
    else if ([kind isEqualToString:@"event"]) type = 2;

    if (type == 1) {
        group.communityKind = @"Публичная страница";
    } else if (type == 2) {
        group.communityKind = @"Мероприятие";
    } else {
        group.communityKind = VKJsonInteger(json, @"is_closed") > 0
            ? @"Закрытая группа" : @"Открытая группа";
    }

    return group;
}

+ (NSMutableDictionary *)peersFromProfiles:(NSArray *)profiles groups:(NSArray *)groups {
    NSMutableDictionary *peers = [NSMutableDictionary dictionary];

    for (NSUInteger i = 0; i < profiles.count; i++) {
        VKUser *user = [self userFromJson:VKJsonDictionaryAt(profiles, i)];
        if (user == nil) continue;
        [peers setObject:user forKey:[NSNumber numberWithLongLong:user.userId]];
    }

    for (NSUInteger i = 0; i < groups.count; i++) {
        VKUser *group = [self communityFromJson:VKJsonDictionaryAt(groups, i)];
        if (group == nil) continue;
        [peers setObject:group forKey:[NSNumber numberWithLongLong:group.userId]];
    }

    return peers;
}

- (NSString *)displayName {
    if (self.isCommunity) return self.firstName.length > 0 ? self.firstName : @"Сообщество";

    NSMutableString *name = [NSMutableString string];
    if (self.firstName.length > 0) [name appendString:self.firstName];
    if (self.lastName.length > 0) {
        if (name.length > 0) [name appendString:@" "];
        [name appendString:self.lastName];
    }

    return name.length > 0 ? name : @"Страница удалена";
}

/// Приложение, из которого человек в сети. Номера — те же, что у самого
/// ВКонтакте: это идентификаторы его клиентов, и других там не бывает.
- (NSString *)applicationName {
    switch (self.onlineApp) {
        case 2274003: return @"Android";
        case 3140623: case 3682744: case 6146827: return @"iPhone";
        case 3697615: return @"Windows Phone";
        case 5027722: return @"VK Messenger";
        default: return nil;
    }
}

- (NSString *)presenceDescription {
    if (self.isCommunity) {
        // Число подписчиков здесь не пишется: на странице оно стоит строкой
        // счётчиков ниже, и раньше выходило дважды подряд.
        return self.communityKind != nil ? self.communityKind : @"Сообщество";
    }

    if (self.online) {
        NSString *application = [self applicationName];
        if (application != nil) {
            return [NSString stringWithFormat:@"Онлайн через %@", application];
        }
        return self.onlineMobile ? @"Онлайн с телефона" : @"Онлайн";
    }

    if (self.lastSeen <= 0) return @"";

    // Род берётся из поля sex. Ошибиться здесь — мелочь, но заметная:
    // «был в сети» под женским именем царапает глаз.
    NSString *verb = self.sex == 1 ? @"Была" : @"Был";
    return [NSString stringWithFormat:@"%@ в сети %@", verb, VKFormatAgo(self.lastSeen)];
}

@end
