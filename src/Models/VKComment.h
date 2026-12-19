//
//  VKComment.h
//  VK2U — комментарий под записью.
//
//  Автор в ответе назван одним числом — from_id, — а имя и фотография
//  лежат отдельно, в profiles и groups того же ответа. Поэтому разбор
//  идёт не по одному комментарию, а по ответу целиком: иначе каждый
//  экран складывал бы этот словарь сам.
//

#import <Foundation/Foundation.h>

@interface VKComment : NSObject

@property (nonatomic, assign) long long commentId;
@property (nonatomic, assign) long long fromId;
@property (nonatomic, assign) NSTimeInterval date;

@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *authorName;
@property (nonatomic, copy) NSString *authorPhoto;

@property (nonatomic, assign) NSInteger likesCount;
@property (nonatomic, assign) BOOL userLikes;

/// Вложения — те же, что у записей и сообщений (VKAttachment).
@property (nonatomic, strong) NSArray *attachments;

/// Имя того, кому отвечают, — если комментарий висит веткой.
@property (nonatomic, copy) NSString *replyToName;

#pragma mark - Ветки
//
// Ответы на комментарий ВКонтакте складывает в его `thread`: сколько их
// всего (`count`) и первые из них (`items`, сколько попросили полем
// `thread_items_count`). У самих ответов свой `reply_to_comment`
// и `parents_stack` с номером корня (дамп vkk1.har). Вложенности глубже
// одной ступени у ВКонтакте нет: ответ на ответ висит в той же ветке.

/// 0 — комментарий к записи, 1 — ответ в ветке.
@property (nonatomic, assign) NSInteger depth;

/// Сколько ответов в ветке всего — по словам сервера.
@property (nonatomic, assign) NSInteger threadCount;

/// Ответы, что уже на руках: первые из `thread.items` или догруженные.
@property (nonatomic, strong) NSMutableArray *replies;

/// Идёт ли догрузка ветки — чтобы строка «Показать ещё» не нажималась дважды.
@property (nonatomic, assign) BOOL loadingReplies;

/// Удалён, но ветка под ним жива. Такой комментарий не выбрасывается,
/// как прежде: вместе с ним пропали бы и все ответы.
@property (nonatomic, assign) BOOL deleted;

/// Сколько ответов ещё не показано.
- (NSInteger)hiddenReplies;

/// Разобрать ответ video.getComments (или wall.getComments — они одинаковы)
/// целиком: items плюс profiles и groups для имён. Ветки разбираются тут же.
+ (NSArray *)commentsFromResponse:(NSDictionary *)response;

/// Разобрать ответ wall.getComments с `comment_id` — то есть ветку:
/// те же комментарии, но все — ответы (глубина 1).
+ (NSArray *)repliesFromResponse:(NSDictionary *)response;

@end
