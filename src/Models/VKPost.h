//
//  VKPost.h
//  VK2U — запись в ленте новостей или на стене.
//

#import <Foundation/Foundation.h>

@class VKUser;

@interface VKPost : NSObject

@property (nonatomic, assign) long long ownerId;
@property (nonatomic, assign) long long postId;

@property (nonatomic, strong) VKUser *author;
@property (nonatomic, copy) NSString *authorName;
@property (nonatomic, copy) NSString *authorPhoto;

@property (nonatomic, assign) NSTimeInterval date;
@property (nonatomic, copy) NSString *text;

@property (nonatomic, strong) NSArray *attachments;    // VKAttachment

/// Репост: чья запись и что в ней. Разворачивается на один уровень —
/// репост репоста показывается как «Запись со стены».
@property (nonatomic, copy) NSString *repostAuthorName;
@property (nonatomic, copy) NSString *repostText;
@property (nonatomic, strong) NSArray *repostAttachments;

@property (nonatomic, assign) NSInteger likes;
@property (nonatomic, assign) NSInteger comments;
@property (nonatomic, assign) NSInteger reposts;
@property (nonatomic, assign) NSInteger views;
@property (nonatomic, assign) BOOL liked;

/// Разбирает и newsfeed.get, и wall.get: у них одинаковые записи,
/// но по-разному названы списки авторов.
+ (NSArray *)postsFromResponse:(NSDictionary *)response;

@end
