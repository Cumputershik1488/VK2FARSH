//
//  VKPostPageViewController.m
//

#import "VKPostPageViewController.h"
#import "VKPostCell.h"
#import "VKCommentCell.h"

#import "VKPost.h"
#import "VKComment.h"
#import "VKAttachment.h"
#import "VKAttachmentOpener.h"
#import "VKProfileViewController.h"

#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKLinkRouter.h"
#import "VKFormat.h"

static const NSInteger VKPostCommentsPage = 30;

/// Сколько первых ответов ветки просить сразу с комментариями. Остальные —
/// по нажатию «Показать ещё»: ветки бывают по сотне ответов, и выкладывать
/// их все под каждым комментарием значит потерять сам разговор.
static const NSInteger VKPostThreadPreview = 3;

/// Больше за раз сервер ответов ветки не отдаёт.
static const NSInteger VKPostThreadPage = 100;

typedef NS_ENUM(NSInteger, VKPostPageSection) {
    VKPostPageSectionPost = 0,
    VKPostPageSectionComments,
    VKPostPageSectionCount
};

@interface VKPostPageViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation VKPostPageViewController {
    long long _ownerId;
    long long _postId;
    NSString *_accessKey;

    VKPost *_post;
    BOOL _expanded;               // развёрнут ли длинный текст

    UITableView *_table;
    UIActivityIndicatorView *_spinner;

    NSMutableArray *_comments;
    NSInteger _commentsTotal;

    /// Строки раздела комментариев, разложенные в список: комментарий,
    /// его ответы, строка «Показать ещё». Пересобирается при каждой
    /// перемене — отдельно считать номер строки для ветки дорого и хрупко.
    NSMutableArray *_rows;
    BOOL _scrolledToComments;
    BOOL _loadingComments;
    BOOL _commentsLoaded;
}

- (id)initWithAttachment:(VKAttachment *)attachment {
    self = [super init];
    if (self == nil) return nil;

    _ownerId = attachment.ownerId;
    _postId = attachment.itemId;
    _accessKey = [attachment.accessKey copy];
    _comments = [NSMutableArray array];
    _rows = [NSMutableArray array];

    return self;
}

- (id)initWithPost:(VKPost *)post {
    self = [super init];
    if (self == nil) return nil;

    _post = post;
    _ownerId = post.ownerId;
    _postId = post.postId;
    _comments = [NSMutableArray array];
    _rows = [NSMutableArray array];

    return self;
}

#pragma mark - Экран

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Запись";
    self.view.backgroundColor = [VKTheme pageBackground];

    _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self;
    _table.delegate = self;
    _table.backgroundColor = [VKTheme feedBackground];
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.view addSubview:_table];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                UIActivityIndicatorViewStyleGray];
    _spinner.autoresizingMask = (UIViewAutoresizingFlexibleLeftMargin |
                                 UIViewAutoresizingFlexibleRightMargin |
                                 UIViewAutoresizingFlexibleTopMargin |
                                 UIViewAutoresizingFlexibleBottomMargin);
    [self.view addSubview:_spinner];

    if (_post == nil) [self loadPost];
    [self loadComments];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    _table.contentInset = UIEdgeInsetsMake([VKTheme topInsetForViewController:self], 0, 0, 0);
    _spinner.center = CGPointMake(self.view.bounds.size.width / 2,
                                  self.view.bounds.size.height / 2);
}

#pragma mark - Данные

/// Строка «-1_12345_ключ» — ею запись и спрашивается.
- (NSString *)identifier {
    NSString *identifier = [NSString stringWithFormat:@"%lld_%lld", _ownerId, _postId];

    if (_accessKey.length > 0) {
        identifier = [identifier stringByAppendingFormat:@"_%@", _accessKey];
    }

    return identifier;
}

- (void)loadPost {
    [_spinner startAnimating];

    NSDictionary *params = [NSDictionary dictionaryWithObjectsAndKeys:
                            [self identifier], @"posts",
                            @"1", @"extended",
                            @"photo_100,first_name,last_name", @"fields",
                            nil];

    __weak VKPostPageViewController *page = self;

    [[VKApi shared] call:@"wall.getById" params:params completion:^(id response, NSError *error) {
        [page postLoaded:response error:error];
    }];
}

- (void)postLoaded:(id)response error:(NSError *)error {
    [_spinner stopAnimating];

    id body = response;

    // Ответ бывает и просто массивом записей — так отвечали прежние
    // версии метода. Разбор ждёт словаря, поэтому массив в него
    // и заворачиваем.
    if ([body isKindOfClass:[NSArray class]]) {
        body = [NSDictionary dictionaryWithObject:body forKey:@"items"];
    }

    NSArray *posts = [VKPost postsFromResponse:body];

    if (posts.count == 0) {
        NSLog(@"[VK2U] запись не пришла: %@", [VKApi describeError:error]);
        return;
    }

    _post = [posts objectAtIndex:0];

    [_table reloadData];
}

- (void)loadComments {
    if (_loadingComments) return;

    _loadingComments = YES;

    NSDictionary *params = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSString stringWithFormat:@"%lld", _ownerId], @"owner_id",
        [NSString stringWithFormat:@"%lld", _postId], @"post_id",
        [NSString stringWithFormat:@"%ld", (long)VKPostCommentsPage], @"count",
        [NSString stringWithFormat:@"%lu", (unsigned long)_comments.count], @"offset",
        @"asc", @"sort",
        [NSString stringWithFormat:@"%ld", (long)VKPostThreadPreview], @"thread_items_count",
        @"1", @"need_likes",
        @"1", @"extended",
        @"photo_100,first_name,last_name", @"fields",
        nil];

    __weak VKPostPageViewController *page = self;

    [[VKApi shared] call:@"wall.getComments" params:params
              completion:^(id response, NSError *error) {
        [page commentsLoaded:response error:error];
    }];
}

- (void)commentsLoaded:(id)response error:(NSError *)error {
    _loadingComments = NO;
    _commentsLoaded = YES;

    if (![response isKindOfClass:[NSDictionary class]]) {
        // Комментарии бывают закрыты владельцем — это не поломка,
        // и кричать об этом окном незачем.
        NSLog(@"[VK2U] комментарии не пришли: %@", [VKApi describeError:error]);
        [_table reloadData];
        return;
    }

    // С ветками `count` — все комментарии вместе с ответами, а верхнего
    // уровня — `current_level_count`. Считать «есть ли ещё» надо по нему:
    // иначе строка «Показать ещё» висела бы вечно.
    _commentsTotal = VKJsonInteger(response, @"current_level_count");
    if (_commentsTotal == 0) _commentsTotal = VKJsonInteger(response, @"count");

    [_comments addObjectsFromArray:[VKComment commentsFromResponse:response]];

    [self rebuildRows];
    [_table reloadData];
    [self scrollToCommentsIfAsked];
}

- (BOOL)hasMoreComments {
    return (NSInteger)_comments.count < _commentsTotal;
}

#pragma mark - Ветки

/// Разложить комментарии с ветками в строки таблицы.
- (void)rebuildRows {
    [_rows removeAllObjects];

    for (VKComment *comment in _comments) {
        [_rows addObject:comment];
        [_rows addObjectsFromArray:comment.replies];

        // Строка догрузки — сам корень ветки, завёрнутый в словарь:
        // по нему и понятно, чью ветку догружать.
        if ([comment hiddenReplies] > 0) {
            [_rows addObject:[NSDictionary dictionaryWithObject:comment forKey:@"more"]];
        }
    }
}

/// Догрузить ветку. Первые ответы уже есть (пришли с комментариями),
/// поэтому первая догрузка берёт ветку с начала и заменяет их, а
/// следующие — если ответов больше сотни — добавляют.
- (void)loadRepliesOf:(VKComment *)root {
    if (root.loadingReplies) return;

    root.loadingReplies = YES;
    [_table reloadData];

    NSInteger offset = (NSInteger)root.replies.count > VKPostThreadPreview
        ? (NSInteger)root.replies.count : 0;

    NSDictionary *params = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSString stringWithFormat:@"%lld", _ownerId], @"owner_id",
        [NSString stringWithFormat:@"%lld", _postId], @"post_id",
        [NSString stringWithFormat:@"%lld", root.commentId], @"comment_id",
        [NSString stringWithFormat:@"%ld", (long)VKPostThreadPage], @"count",
        [NSString stringWithFormat:@"%ld", (long)offset], @"offset",
        @"asc", @"sort",
        @"1", @"need_likes",
        @"1", @"extended",
        @"photo_100,first_name,last_name", @"fields",
        nil];

    __weak VKPostPageViewController *page = self;

    [[VKApi shared] call:@"wall.getComments" params:params
              completion:^(id response, NSError *error) {
        [page replies:response error:error of:root offset:offset];
    }];
}

- (void)replies:(id)response error:(NSError *)error of:(VKComment *)root offset:(NSInteger)offset {
    root.loadingReplies = NO;

    if (![response isKindOfClass:[NSDictionary class]]) {
        NSLog(@"[VK2U] ветка %lld не пришла: %@", root.commentId, [VKApi describeError:error]);
        [_table reloadData];
        return;
    }

    NSArray *replies = [VKComment repliesFromResponse:response];

    if (offset == 0) [root.replies removeAllObjects];
    [root.replies addObjectsFromArray:replies];

    // Сервер знает число точнее нас: пока смотрели, могли и ответить.
    NSInteger total = VKJsonInteger(response, @"count");
    if (total > 0) root.threadCount = total;

    // Пришло меньше, чем обещано, и больше не придёт — не зовём
    // «Показать ещё» к пустоте.
    if (replies.count == 0) root.threadCount = (NSInteger)root.replies.count;

    NSLog(@"[VK2U] ветка %lld: %lu из %ld", root.commentId,
          (unsigned long)root.replies.count, (long)root.threadCount);

    [self rebuildRows];
    [_table reloadData];
}

/// Открыться на комментариях — один раз, когда они пришли.
- (void)scrollToCommentsIfAsked {
    if (!self.startsAtComments || _scrolledToComments) return;
    if ([_table numberOfRowsInSection:VKPostPageSectionComments] == 0) return;

    _scrolledToComments = YES;

    [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0
                                                      inSection:VKPostPageSectionComments]
                  atScrollPosition:UITableViewScrollPositionTop
                          animated:NO];
}

#pragma mark - Таблица

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return VKPostPageSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == VKPostPageSectionPost) return _post != nil ? 1 : 0;

    if (_comments.count == 0) return _commentsLoaded ? 1 : 0;
    return (NSInteger)_rows.count + ([self hasMoreComments] ? 1 : 0);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section != VKPostPageSectionComments) return nil;
    if (_comments.count == 0) return nil;

    return @"Комментарии";
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == VKPostPageSectionPost) {
        return [VKPostCell heightForPost:_post
                                   width:tableView.bounds.size.width
                                expanded:_expanded];
    }

    if (_comments.count == 0) return 60.0;
    if (indexPath.row >= (NSInteger)_rows.count) return 44.0;

    id row = [_rows objectAtIndex:(NSUInteger)indexPath.row];
    if (![row isKindOfClass:[VKComment class]]) return 36.0;

    return [VKCommentCell heightForComment:row width:tableView.bounds.size.width];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == VKPostPageSectionPost) return [self postCellIn:tableView];

    if (_comments.count > 0 && indexPath.row < (NSInteger)_rows.count
            && ![[_rows objectAtIndex:(NSUInteger)indexPath.row] isKindOfClass:[VKComment class]]) {
        return [self moreRepliesCellIn:tableView
                                  root:[[_rows objectAtIndex:(NSUInteger)indexPath.row]
                                        objectForKey:@"more"]];
    }

    if (_comments.count == 0 || indexPath.row >= (NSInteger)_rows.count) {
        static NSString *plain = @"plain";

        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:plain];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                          reuseIdentifier:plain];
            cell.textLabel.font = [UIFont systemFontOfSize:14.0];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
        }

        if (_comments.count == 0) {
            cell.textLabel.text = @"Комментариев пока нет";
            cell.textLabel.textColor = [VKTheme secondaryText];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = @"Показать ещё";
            cell.textLabel.textColor = [VKTheme blue];
            cell.selectionStyle = UITableViewCellSelectionStyleBlue;
        }

        return cell;
    }

    static NSString *identifier = @"comment";

    VKCommentCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKCommentCell alloc] initWithStyle:UITableViewCellStyleDefault
                                    reuseIdentifier:identifier];
    }

    VKComment *comment = [_rows objectAtIndex:(NSUInteger)indexPath.row];
    [cell fillWithComment:comment];

    __weak VKPostPageViewController *page = self;

    cell.onAttachment = ^(NSInteger index) {
        if (index < 0 || index >= (NSInteger)comment.attachments.count) return;

        [VKAttachmentOpener open:[comment.attachments objectAtIndex:(NSUInteger)index]
                      neighbours:comment.attachments
                            from:page];
    };

    return cell;
}

/// «Показать ещё 5 ответов» — под последним видимым ответом ветки,
/// с тем же отступом, что и ответы: так видно, к чьей ветке она.
- (UITableViewCell *)moreRepliesCellIn:(UITableView *)tableView root:(VKComment *)root {
    static NSString *identifier = @"more-replies";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:13.0];
        cell.textLabel.textColor = [VKTheme blue];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.indentationWidth = 58.0;
        cell.indentationLevel = 1;
        cell.selectionStyle = UITableViewCellSelectionStyleGray;
    }

    NSInteger hidden = [root hiddenReplies];

    cell.textLabel.text = root.loadingReplies
        ? @"Загрузка…"
        : [NSString stringWithFormat:@"Показать ещё %ld %@", (long)hidden,
           VKPlural(hidden, @"ответ", @"ответа", @"ответов")];

    return cell;
}

- (UITableViewCell *)postCellIn:(UITableView *)tableView {
    static NSString *identifier = @"post";

    VKPostCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKPostCell alloc] initWithStyle:UITableViewCellStyleDefault
                                 reuseIdentifier:identifier];
    }

    [cell fillWithPost:_post expanded:_expanded];

    __weak VKPostPageViewController *page = self;

    cell.onExpand = ^{ [page expandText]; };
    cell.onAuthor = ^{ [page openAuthor]; };
    cell.onLink = ^(NSString *address) { [page openAddress:address]; };

    cell.onAttachment = ^(VKAttachment *attachment) {
        [page openAttachment:attachment];
    };

    cell.onPhoto = ^(NSInteger index) { [page openFirstPicture]; };

    // Комментарии тут же, под записью, — кнопка к ним и прокручивает.
    cell.onComments = ^{ [page scrollToComments]; };

    return cell;
}

#pragma mark - Действия

- (void)scrollToComments {
    if ([_table numberOfRowsInSection:VKPostPageSectionComments] == 0) return;

    [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0
                                                      inSection:VKPostPageSectionComments]
                  atScrollPosition:UITableViewScrollPositionTop
                          animated:YES];
}

- (void)expandText {
    _expanded = YES;
    [_table reloadData];
}

- (void)openAuthor {
    VKProfileViewController *profile =
        [[VKProfileViewController alloc] initWithUserId:_post.ownerId];

    [self.navigationController pushViewController:profile animated:YES];
}

/// Ссылка из текста записи или комментария. Своя запись, человек,
/// сообщество — своим экраном, прочее — браузером (см. VKLinkRouter.h).
- (void)openAddress:(NSString *)address {
    [VKLinkRouter open:address from:self];
}

- (NSArray *)attachments {
    return _post.attachments.count > 0 ? _post.attachments : _post.repostAttachments;
}

- (void)openAttachment:(VKAttachment *)attachment {
    [VKAttachmentOpener open:attachment neighbours:[self attachments] from:self];
}

/// Нажали по крупной картинке записи — открывается то же, что нарисовано.
- (void)openFirstPicture {
    NSArray *attachments = [self attachments];

    for (NSUInteger i = 0; i < attachments.count; i++) {
        VKAttachment *attachment = [attachments objectAtIndex:i];

        if ([attachment showsAsPicture]) {
            [self openAttachment:attachment];
            return;
        }
    }
}

/// Комментарии — строками в духе iOS 6; сама запись наверху — карточкой,
/// её оформляет ячейка.
- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == VKPostPageSectionComments) {
        [VKTheme applyListRowStyleTo:cell];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (indexPath.section != VKPostPageSectionComments) return;
    if (_comments.count == 0) return;

    if (indexPath.row < (NSInteger)_rows.count) {
        id row = [_rows objectAtIndex:(NSUInteger)indexPath.row];

        if ([row isKindOfClass:[NSDictionary class]]) {
            [self loadRepliesOf:[row objectForKey:@"more"]];
        }
        return;
    }

    [self loadComments];
}

@end
