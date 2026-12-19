//
//  VKMessage.m
//

#import "VKMessage.h"
#import "VKUser.h"
#import "VKAttachment.h"
#import "VKJson.h"
#import "VKFormat.h"

@implementation VKMessage

+ (VKMessage *)messageFromJson:(NSDictionary *)json peers:(NSDictionary *)peers {
    if (![json isKindOfClass:[NSDictionary class]]) return nil;

    VKMessage *message = [[VKMessage alloc] init];

    message.messageId = VKJsonLongLong(json, @"id");
    message.conversationMessageId = VKJsonLongLong(json, @"conversation_message_id");
    message.peerId = VKJsonLongLong(json, @"peer_id");
    message.fromId = VKJsonLongLong(json, @"from_id");
    message.date = VKJsonDouble(json, @"date");
    message.text = VKFormatPlainText(VKJsonString(json, @"text"));
    message.outgoing = VKJsonInteger(json, @"out") != 0;

    message.attachments = [VKAttachment attachmentsFromJson:VKJsonArray(json, @"attachments")];

    NSArray *forwarded = VKJsonArray(json, @"fwd_messages");
    message.forwardedCount = (NSInteger)forwarded.count;

    if (forwarded.count > 0) {
        NSDictionary *first = VKJsonDictionaryAt(forwarded, 0);
        NSString *text = VKJsonString(first, @"text");
        long long author = VKJsonLongLong(first, @"from_id");

        VKUser *sender = [peers objectForKey:[NSNumber numberWithLongLong:author]];
        NSString *name = sender != nil ? [sender displayName] : @"Сообщение";

        message.forwardedPreview = text.length > 0
            ? [NSString stringWithFormat:@"%@: %@", name, text]
            : [NSString stringWithFormat:@"%@: вложение", name];
    }

    NSDictionary *reply = VKJsonDictionary(json, @"reply_message");
    if (reply != nil) {
        NSString *text = VKJsonString(reply, @"text");
        long long author = VKJsonLongLong(reply, @"from_id");

        VKUser *sender = [peers objectForKey:[NSNumber numberWithLongLong:author]];
        NSString *name = sender != nil ? [sender displayName] : @"Ответ";

        message.replyPreview = text.length > 0
            ? [NSString stringWithFormat:@"%@: %@", name, text]
            : [NSString stringWithFormat:@"%@: вложение", name];
    }

    NSDictionary *action = VKJsonDictionary(json, @"action");
    if (action != nil) {
        message.serviceText = [self describeAction:action peers:peers author:message.fromId];
    }

    return message;
}

/// Служебные сообщения беседы. Список неполный намеренно: сюда попадает
/// только то, что действительно встречается, а на прочее есть общая строка —
/// лучше сухо, чем «(null)» посреди переписки.
+ (NSString *)describeAction:(NSDictionary *)action
                       peers:(NSDictionary *)peers
                      author:(long long)author {
    NSString *kind = VKJsonString(action, @"type");

    VKUser *who = [peers objectForKey:[NSNumber numberWithLongLong:author]];
    NSString *name = who != nil ? [who displayName] : @"Участник";

    long long memberId = VKJsonLongLong(action, @"member_id");
    VKUser *member = [peers objectForKey:[NSNumber numberWithLongLong:memberId]];
    NSString *memberName = member != nil ? [member displayName] : @"участника";

    if ([kind isEqualToString:@"chat_create"]) {
        return [NSString stringWithFormat:@"%@ создал беседу «%@»", name,
                VKJsonString(action, @"text")];
    }
    if ([kind isEqualToString:@"chat_title_update"]) {
        return [NSString stringWithFormat:@"%@ изменил название на «%@»", name,
                VKJsonString(action, @"text")];
    }
    if ([kind isEqualToString:@"chat_photo_update"]) {
        return [NSString stringWithFormat:@"%@ обновил фотографию беседы", name];
    }
    if ([kind isEqualToString:@"chat_photo_remove"]) {
        return [NSString stringWithFormat:@"%@ удалил фотографию беседы", name];
    }
    if ([kind isEqualToString:@"chat_invite_user"]) {
        // Человек, вернувшийся сам, приходит с member_id, равным автору.
        if (memberId == author) return [NSString stringWithFormat:@"%@ вернулся в беседу", name];
        return [NSString stringWithFormat:@"%@ пригласил %@", name, memberName];
    }
    if ([kind isEqualToString:@"chat_invite_user_by_link"]) {
        return [NSString stringWithFormat:@"%@ присоединился по ссылке", name];
    }
    if ([kind isEqualToString:@"chat_kick_user"]) {
        if (memberId == author) return [NSString stringWithFormat:@"%@ покинул беседу", name];
        return [NSString stringWithFormat:@"%@ исключил %@", name, memberName];
    }
    if ([kind isEqualToString:@"chat_pin_message"]) {
        return [NSString stringWithFormat:@"%@ закрепил сообщение", name];
    }
    if ([kind isEqualToString:@"chat_unpin_message"]) {
        return [NSString stringWithFormat:@"%@ открепил сообщение", name];
    }

    return @"Служебное сообщение";
}

- (NSString *)previewText {
    if (self.serviceText.length > 0) return self.serviceText;
    if (self.text.length > 0) return self.text;

    if (self.attachments.count > 0) {
        VKAttachment *first = [self.attachments objectAtIndex:0];
        return [first summary];
    }

    if (self.forwardedCount > 0) {
        return [NSString stringWithFormat:@"%ld пересланных", (long)self.forwardedCount];
    }

    return @"";
}

@end
