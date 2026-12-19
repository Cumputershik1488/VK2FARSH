//
//  VKComment.m
//

#import "VKComment.h"
#import "VKAttachment.h"
#import "VKUser.h"
#import "VKJson.h"
#import "VKFormat.h"

@implementation VKComment

- (NSInteger)hiddenReplies {
    return MAX(0, self.threadCount - (NSInteger)self.replies.count);
}

/**
 * Один комментарий. `peers` — имена и фотографии из profiles и groups
 * того же ответа: авторы ответов в ветках лежат там же, что и авторы
 * комментариев верхнего уровня.
 */
+ (VKComment *)commentFromJson:(NSDictionary *)body
                         peers:(NSDictionary *)peers
                         depth:(NSInteger)depth {
    NSDictionary *thread = VKJsonDictionary(body, @"thread");
    NSInteger threadCount = VKJsonInteger(thread, @"count");

    // Удалённые приходят пустыми, с одним лишь `deleted`. Одинокий
    // удалённый показывать незачем, а вот удалённый с ответами — надо:
    // иначе вместе с ним исчезла бы вся ветка.
    BOOL deleted = VKJsonBool(body, @"deleted");
    if (deleted && threadCount == 0) return nil;

    VKComment *comment = [[VKComment alloc] init];

    comment.commentId = VKJsonLongLong(body, @"id");
    comment.fromId = VKJsonLongLong(body, @"from_id");
    comment.date = VKJsonDouble(body, @"date");
    comment.depth = depth;
    comment.deleted = deleted;
    comment.threadCount = threadCount;
    comment.replies = [NSMutableArray array];

    if (deleted) {
        comment.text = @"Комментарий удалён";
        comment.authorName = @"";
        comment.attachments = [NSArray array];
        return comment;
    }

    // Разметку вида [id123|Имя] здесь же превращаем в подпись: в отличие
    // от текста записи, комментарий не рисуется через CoreText.
    comment.text = VKFormatPlainText(VKJsonString(body, @"text"));

    NSDictionary *likes = VKJsonDictionary(body, @"likes");
    comment.likesCount = VKJsonInteger(likes, @"count");
    comment.userLikes = VKJsonInteger(likes, @"user_likes") != 0;

    comment.attachments = [VKAttachment attachmentsFromJson:
                           VKJsonArray(body, @"attachments")];

    VKUser *author = [peers objectForKey:[NSNumber numberWithLongLong:comment.fromId]];

    comment.authorName = author != nil ? [author displayName] : @"Неизвестно";
    comment.authorPhoto = author.photo;

    long long replyTo = VKJsonLongLong(body, @"reply_to_user");
    if (replyTo != 0 && replyTo != comment.fromId) {
        VKUser *answered = [peers objectForKey:[NSNumber numberWithLongLong:replyTo]];
        comment.replyToName = [answered displayName];
    }

    // Первые ответы ветки приходят прямо здесь — сколько попросили.
    NSArray *items = VKJsonArray(thread, @"items");

    for (NSUInteger i = 0; i < items.count; i++) {
        VKComment *reply = [self commentFromJson:VKJsonDictionaryAt(items, i)
                                           peers:peers
                                           depth:depth + 1];
        if (reply != nil) [comment.replies addObject:reply];
    }

    return comment;
}

+ (NSArray *)commentsFromResponse:(NSDictionary *)response depth:(NSInteger)depth {
    NSArray *items = VKJsonArray(response, @"items");
    if (items.count == 0) return [NSArray array];

    NSDictionary *peers = [VKUser peersFromProfiles:VKJsonArray(response, @"profiles")
                                             groups:VKJsonArray(response, @"groups")];

    NSMutableArray *comments = [NSMutableArray array];

    for (NSUInteger i = 0; i < items.count; i++) {
        NSDictionary *body = VKJsonDictionaryAt(items, i);
        if (body == nil) continue;

        VKComment *comment = [self commentFromJson:body peers:peers depth:depth];
        if (comment != nil) [comments addObject:comment];
    }

    return comments;
}

+ (NSArray *)commentsFromResponse:(NSDictionary *)response {
    return [self commentsFromResponse:response depth:0];
}

+ (NSArray *)repliesFromResponse:(NSDictionary *)response {
    return [self commentsFromResponse:response depth:1];
}

@end
