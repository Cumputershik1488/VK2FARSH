//
//  VKConversation.m
//

#import "VKConversation.h"
#import "VKMessage.h"
#import "VKUser.h"
#import "VKJson.h"
#import "VKFormat.h"

@implementation VKConversation

+ (NSArray *)conversationsFromResponse:(NSDictionary *)response {
    NSMutableArray *result = [NSMutableArray array];
    if (![response isKindOfClass:[NSDictionary class]]) return result;

    NSMutableDictionary *peers = [VKUser peersFromProfiles:VKJsonArray(response, @"profiles")
                                                    groups:VKJsonArray(response, @"groups")];

    NSArray *items = VKJsonArray(response, @"items");

    for (NSUInteger i = 0; i < items.count; i++) {
        NSDictionary *item = VKJsonDictionaryAt(items, i);
        NSDictionary *body = VKJsonDictionary(item, @"conversation");
        if (body == nil) continue;

        VKConversation *conversation = [[VKConversation alloc] init];

        NSDictionary *peer = VKJsonDictionary(body, @"peer");
        conversation.peerId = VKJsonLongLong(peer, @"id");

        NSString *kind = VKJsonString(peer, @"type");
        conversation.isGroupChat = [kind isEqualToString:@"chat"];

        NSDictionary *settings = VKJsonDictionary(body, @"chat_settings");

        if (conversation.isGroupChat) {
            conversation.title = VKJsonString(settings, @"title");

            NSDictionary *photo = VKJsonDictionary(settings, @"photo");
            conversation.photo = VKJsonString(photo, @"photo_100");
            if (conversation.photo == nil) conversation.photo = VKJsonString(photo, @"photo_50");
        } else {
            VKUser *who = [peers objectForKey:
                           [NSNumber numberWithLongLong:conversation.peerId]];
            conversation.peer = who;
            conversation.title = who != nil ? [who displayName] : @"Диалог";
            conversation.photo = who.photo;
        }

        conversation.unreadCount = VKJsonInteger(body, @"unread_count");

        NSDictionary *pushes = VKJsonDictionary(body, @"push_settings");
        conversation.muted = VKJsonBool(pushes, @"disabled_forever")
                          || VKJsonBool(pushes, @"no_sound");

        NSDictionary *lastJson = VKJsonDictionary(item, @"last_message");
        if (lastJson != nil) {
            VKMessage *last = [VKMessage messageFromJson:lastJson peers:peers];
            conversation.lastMessage = last;

            // В беседе перед текстом показывается, кто написал. В личной
            // переписке это лишнее: собеседник и так один.
            if (conversation.isGroupChat) {
                conversation.lastSender = [peers objectForKey:
                                           [NSNumber numberWithLongLong:last.fromId]];
            }

            // Галочка «прочитано» ставится только на своё последнее
            // сообщение, и только если номер дочитанного собеседником
            // не меньше номера этого сообщения.
            long long outRead = VKJsonLongLong(body, @"out_read");
            conversation.lastReadByPeer = last.outgoing && last.messageId <= outRead;
        }

        [result addObject:conversation];
    }

    return result;
}

- (NSString *)dateText {
    if (self.lastMessage == nil) return @"";
    return VKFormatListDate(self.lastMessage.date);
}

@end
