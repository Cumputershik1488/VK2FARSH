//
//  VKPost.m
//

#import "VKPost.h"
#import "VKUser.h"
#import "VKAttachment.h"
#import "VKJson.h"
#import "VKFormat.h"

@implementation VKPost

+ (VKPost *)postFromJson:(NSDictionary *)json peers:(NSDictionary *)peers {
    if (![json isKindOfClass:[NSDictionary class]]) return nil;

    VKPost *post = [[VKPost alloc] init];

    post.ownerId = VKJsonLongLong(json, @"source_id");      // так зовётся в ленте
    if (post.ownerId == 0) post.ownerId = VKJsonLongLong(json, @"owner_id");
    if (post.ownerId == 0) post.ownerId = VKJsonLongLong(json, @"from_id");

    post.postId = VKJsonLongLong(json, @"post_id");
    if (post.postId == 0) post.postId = VKJsonLongLong(json, @"id");

    post.date = VKJsonDouble(json, @"date");
    post.text = VKFormatPlainText(VKJsonString(json, @"text"));

    VKUser *author = [peers objectForKey:[NSNumber numberWithLongLong:post.ownerId]];
    post.author = author;
    post.authorName = author != nil ? [author displayName] : @"Запись";
    post.authorPhoto = author.photo;

    post.attachments = [VKAttachment attachmentsFromJson:VKJsonArray(json, @"attachments")];

    NSDictionary *likes = VKJsonDictionary(json, @"likes");
    post.likes = VKJsonInteger(likes, @"count");
    post.liked = VKJsonInteger(likes, @"user_likes") != 0;

    post.comments = VKJsonInteger(VKJsonDictionary(json, @"comments"), @"count");
    post.reposts = VKJsonInteger(VKJsonDictionary(json, @"reposts"), @"count");
    post.views = VKJsonInteger(VKJsonDictionary(json, @"views"), @"count");

    // Репост. Разворачивается на один уровень: вложенные репосты в списке
    // всё равно не разглядеть, а дерево из них вырастает быстро.
    NSArray *copies = VKJsonArray(json, @"copy_history");
    NSDictionary *original = VKJsonDictionaryAt(copies, 0);

    if (original != nil) {
        long long originalOwner = VKJsonLongLong(original, @"from_id");
        if (originalOwner == 0) originalOwner = VKJsonLongLong(original, @"owner_id");

        VKUser *originalAuthor = [peers objectForKey:
                                  [NSNumber numberWithLongLong:originalOwner]];

        post.repostAuthorName = originalAuthor != nil
            ? [originalAuthor displayName] : @"Запись со стены";
        post.repostText = VKFormatPlainText(VKJsonString(original, @"text"));
        post.repostAttachments = [VKAttachment attachmentsFromJson:
                                  VKJsonArray(original, @"attachments")];
    }

    return post;
}

+ (NSArray *)postsFromResponse:(NSDictionary *)response {
    NSMutableArray *result = [NSMutableArray array];
    if (![response isKindOfClass:[NSDictionary class]]) return result;

    NSMutableDictionary *peers = [VKUser peersFromProfiles:VKJsonArray(response, @"profiles")
                                                    groups:VKJsonArray(response, @"groups")];

    NSArray *items = VKJsonArray(response, @"items");

    for (NSUInteger i = 0; i < items.count; i++) {
        NSDictionary *item = VKJsonDictionaryAt(items, i);

        // В ленте попадаются не только записи: подборки фотографий, друзья,
        // «люди, которых вы можете знать». Их мы не показываем — верстать
        // каждый вид отдельно значит утроить экран ради редкого случая.
        NSString *kind = VKJsonString(item, @"type");
        if (kind != nil && ![kind isEqualToString:@"post"]) continue;

        VKPost *post = [self postFromJson:item peers:peers];
        if (post != nil) [result addObject:post];
    }

    return result;
}

@end
