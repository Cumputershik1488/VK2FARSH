//
//  VKVideoSectionViewController.m
//

#import "VKVideoSectionViewController.h"
#import "VKAttachment.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKFormat.h"
#import "VKImageLoader.h"
#import "VKVideoPlayer.h"
#import "VKVideoViewController.h"

const CGFloat VKCatalogRowHeight = 86.0;
const CGFloat VKCatalogHeaderHeight = 34.0;

static const CGFloat VKCatalogThumbWidth = 120.0;

@implementation VKVideoSectionViewController {
    NSString *_section;
    NSString *_link;          // адрес подстраницы вместо номера раздела
    NSString *_nextFrom;      // указатель на продолжение, как в ленте

    /**
     * Что уже показано.
     *
     * Следующую страницу раздела сервер отдаёт не «остатком», а целым
     * ответом, и головные блоки в нём повторяются: та же «История
     * просмотров» с теми же записями приходила снова и снова, и список
     * на третьей странице состоял из одних повторов.
     *
     * Поэтому всё, что уже попало в список, запоминается по опознавателю
     * и второй раз не добавляется.
     */
    NSMutableSet *_seen;

    /// Последний показанный заголовок: два одинаковых подряд — это тоже
    /// повтор, даже если записи под ними разные.
    NSString *_lastHeader;

    /// Каким способом этот раздел удалось спросить (см. ways).
    NSUInteger _way;
}

/**
 * Версия API для каталога.
 *
 * Всё приложение ходит с v=5.131 — этой версии хватает всему остальному
 * и она предсказуемее новых. Но каталог видео за ней не поспевает: на
 * 5.131 ВКонтакте отдаёт четыре раздела, а настоящему приложению
 * (в дампе видно его разделы: «Мои», «Топ», «Подписки», «Каналы и авторы»,
 * «Политика») — заметно больше. Поэтому именно у catalog.* версия своя.
 */
+ (NSString *)catalogVersion {
    return @"5.245";
}

- (id)initWithLink:(NSString *)address title:(NSString *)title {
    return [self initWithSection:nil link:address title:title];
}

- (id)initWithSection:(NSString *)section link:(NSString *)link title:(NSString *)title {
    self = [self initWithSection:section title:title];
    if (self) {
        _link = [link copy];
    }
    return self;
}

- (id)initWithSection:(NSString *)section title:(NSString *)title {
    self = [super init];
    if (self) {
        _section = [section copy];
        self.title = title.length > 0 ? title : @"Каталог";

        self.pageSize = 30;
        self.showsMenuButton = NO;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.tableView.rowHeight = VKCatalogRowHeight;
}

#pragma mark - Данные

/**
 * Раздел листается указателем, а не смещением.
 *
 * Продолжение раздела сервер называет сам — `next_from` у самого раздела
 * или у последнего блока в нём. Смещения здесь нет вовсе: блоки разной
 * длины, и «следующие тридцать» для них ничего не значат.
 */
- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    if (_section.length == 0 && _link.length == 0) {
        completion([NSArray array], NO, nil);
        return;
    }

    if (offset == 0) {
        _nextFrom = nil;
    } else if (_nextFrom.length == 0) {
        completion([NSArray array], NO, nil);
        return;
    }

    [self askWay:_way from:offset completion:completion];
}

/**
 * Способы спросить раздел — от проверенного к запасным.
 *
 * Их несколько не от хорошей жизни. Раздел адресуется двумя разными
 * вещами, и обе повели себя плохо:
 *
 *   * по номеру (`section_id`) сервер отвечал не тем разделом, о котором
 *     спрашивали, а разделом по умолчанию — «Мои». Ошибки при этом нет,
 *     подмену видно только по названию в ответе;
 *   * по адресу (`url`) он отвечает ошибкой 10 «Internal server error».
 *
 * В дампе настоящего приложения способ ровно один: `section_id`,
 * `need_blocks=1` и `v=5.172`, — и этого сочетания мы не пробовали
 * ни разу: ходили без need_blocks и на своей версии. Оно идёт первым.
 * Дальше — те же ключи на нашей версии каталога, потом адрес.
 *
 * Что сработало, запоминается: следующие страницы того же раздела
 * спрашиваются уже только этим способом.
 */
- (NSArray *)ways {
    NSMutableArray *ways = [NSMutableArray array];
    NSString *ours = [VKVideoSectionViewController catalogVersion];

    if (_section.length > 0) {
        [ways addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                         @"section_id", @"by", @"5.172", @"v", nil]];
        [ways addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                         @"section_id", @"by", ours, @"v", nil]];
    }

    if (_link.length > 0) {
        [ways addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                         @"url", @"by", ours, @"v", nil]];
        [ways addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                         @"url", @"by", @"5.172", @"v", nil]];
    }

    return ways;
}

- (void)askWay:(NSUInteger)way
          from:(NSInteger)offset
    completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSArray *ways = [self ways];

    if (way >= ways.count) {
        NSLog(@"[VK2U/каталог] «%@»: ни один способ не подошёл", self.title);
        completion([NSArray array], NO, nil);
        return;
    }

    NSDictionary *how = [ways objectAtIndex:way];
    NSString *by = [how objectForKey:@"by"];
    NSString *version = [how objectForKey:@"v"];
    NSString *asked = [by isEqualToString:@"url"] ? _link : _section;

    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:asked forKey:by];
    [params setObject:version forKey:@"v"];
    [params setObject:@"1" forKey:@"extended"];

    // need_blocks — так спрашивает и настоящее приложение (видно в дампе).
    // Без него сервер вправе вернуть один скелет раздела, без содержимого.
    [params setObject:@"1" forKey:@"need_blocks"];

    if (_nextFrom.length > 0) [params setObject:_nextFrom forKey:@"start_from"];

    // Перебор начинается с чистого листа: неудачная попытка успевает
    // положить в «уже показано» записи, которых на экране так и не было.
    if (offset == 0) {
        _seen = [NSMutableSet set];
        _lastHeader = nil;
    }

    [[VKApi shared] call:@"catalog.getSection" params:params completion:^(id response, NSError *error) {
        [self describeAnswer:response asked:asked by:by version:version error:error];

        NSArray *rows = [self rowsFromCatalog:response];

        // Пусто — пробуем следующим способом, но только на первой
        // странице: на середине списка перебор означал бы, что раздел
        // начинается заново.
        if (rows.count == 0 && offset == 0 && way + 1 < ways.count) {
            [self askWay:way + 1 from:offset completion:completion];
            return;
        }

        _way = way;
        _nextFrom = [self continuationIn:response];

        if (rows.count == 0) {
            NSLog(@"[VK2U/каталог] раздел пуст: %@",
                  error != nil ? [VKApi describeError:error] : [self describe:response]);
        }

        completion(rows, _nextFrom.length > 0 && rows.count > 0, error);
    }];
}

/**
 * Что спросили и что пришло — одной строкой в журнал.
 *
 * Раздел отвечает своим названием и своим адресом, и по ним сразу видно,
 * тот ли раздел пришёл. Если на «Политику» отвечают «Мои» с историей
 * просмотра — значит сервер не узнал вопроса и отдал раздел по умолчанию.
 */
- (void)describeAnswer:(id)response
                 asked:(NSString *)asked
                    by:(NSString *)by
               version:(NSString *)version
                 error:(NSError *)error {
    // Номер длинный и нечитаемый — от него хватит хвоста; адрес короткий
    // и осмысленный, его пишем целиком.
    NSString *shown = [by isEqualToString:@"url"]
        ? asked
        : [asked substringFromIndex:(asked.length > 12 ? asked.length - 12 : 0)];

    NSDictionary *section = VKJsonDictionary(response, @"section");

    if (section == nil) {
        NSLog(@"[VK2U/каталог] «%@» ← %@ %@ (v=%@): %@", self.title, by, shown, version,
              error != nil ? [VKApi describeError:error] : [self describe:response]);
        return;
    }

    NSArray *blocks = VKJsonArray(section, @"blocks");
    NSMutableArray *urls = [NSMutableArray array];

    for (NSUInteger i = 0; i < blocks.count; i++) {
        NSString *url = VKJsonString(VKJsonDictionaryAt(blocks, i), @"url");
        [urls addObject:url.length > 0 ? [url lastPathComponent] : @"—"];
    }

    NSLog(@"[VK2U/каталог] «%@» ← %@ %@ (v=%@): пришло «%@» (%@), блоков %lu: %@",
          self.title, by, shown, version,
          VKJsonString(section, @"title"), VKJsonString(section, @"url"),
          (unsigned long)blocks.count, [urls componentsJoinedByString:@", "]);
}

/**
 * Где продолжать.
 *
 * Сперва спрашиваем сам раздел: его указатель двигает всю страницу
 * целиком. Если его нет, берём указатель последнего блока, а не первого:
 * блоки идут сверху вниз, и продолжать надо с того места, где список
 * кончился. Указатель первого блока листает только его — а головные
 * блоки при этом приходят заново, и список наполняется повторами.
 */
- (NSString *)continuationIn:(id)response {
    NSDictionary *section = VKJsonDictionary(response, @"section");

    NSString *next = VKJsonString(section, @"next_from");
    if (next.length > 0) return next;

    NSArray *blocks = VKJsonArray(section, @"blocks");

    for (NSInteger i = (NSInteger)blocks.count - 1; i >= 0; i--) {
        next = VKJsonString(VKJsonDictionaryAt(blocks, (NSUInteger)i), @"next_from");
        if (next.length > 0) return next;
    }

    return nil;
}

- (NSString *)emptyMessage {
    return @"В этом разделе пусто";
}

/**
 * Разбор ответа catalog.*.
 *
 * Блоки ссылаются на записи номерами «владелец_запись», а сами записи
 * лежат отдельным списком. Поэтому сначала строится указатель
 * «номер → запись», а потом блоки читаются по порядку.
 */
- (NSArray *)rowsFromCatalog:(id)response {
    if (![response isKindOfClass:[NSDictionary class]]) return nil;

    NSDictionary *section = VKJsonDictionary(response, @"section");

    // Раздел себя называет сам — этим именем и подписываем экран, если
    // своего у нас не было. Оно точнее того, что стояло в ссылке:
    // «Документальное» вместо «Политика».
    NSString *name = VKJsonString(section, @"title");
    if (name.length > 0 && (self.title.length == 0 || [self.title isEqualToString:@"Каталог"])) {
        self.title = name;
    }
    NSArray *blocks = VKJsonArray(section, @"blocks");
    NSArray *videos = VKJsonArray(response, @"videos");
    NSArray *albums = VKJsonArray(response, @"albums");

    if (blocks.count == 0) return nil;

    NSMutableDictionary *byId = [NSMutableDictionary dictionary];

    for (NSUInteger i = 0; i < videos.count; i++) {
        NSDictionary *body = VKJsonDictionaryAt(videos, i);
        if (body == nil) continue;

        NSString *key = [NSString stringWithFormat:@"%lld_%lld",
                         VKJsonLongLong(body, @"owner_id"), VKJsonLongLong(body, @"id")];

        [byId setObject:body forKey:key];
    }

    NSMutableArray *rows = [NSMutableArray array];

    for (NSUInteger i = 0; i < blocks.count; i++) {
        NSDictionary *block = VKJsonDictionaryAt(blocks, i);

        NSString *kind = VKJsonString(block, @"data_type");

        // Подборки альбомов — «Мои», «Сохранённые»: у них вместо записей
        // ссылки на альбомы, и открываются они своим списком.
        // Ссылки — это подстраницы раздела: «Закладки», «Загруженные»,
        // «Мне нравится». У них свои адреса, и открываются они так же.
        if ([kind isEqualToString:@"links"]) {
            NSArray *found = [self linksFrom:VKJsonArray(response, @"links")
                                        ids:VKJsonArray(block, @"links_ids")];
            if (found.count == 0) continue;

            [self addHeader:VKJsonString(VKJsonDictionary(block, @"layout"), @"title")
                       into:rows];
            [rows addObjectsFromArray:found];
            continue;
        }

        if ([kind isEqualToString:@"albums"]) {
            // Именно те альбомы, на которые ссылается этот блок. Раньше
            // брались все из ответа — и при двух блоках подряд каждый
            // показывал весь список целиком.
            NSArray *found = [self albumsFrom:albums ids:VKJsonArray(block, @"albums_ids")];
            if (found.count == 0) continue;

            [self addHeader:[self titleOf:block] into:rows];
            [rows addObjectsFromArray:found];
            continue;
        }

        if (![kind isEqualToString:@"videos"]) continue;   // ссылки и прочее пропускаем

        NSArray *ids = VKJsonArray(block, @"videos_ids");
        if (ids.count == 0) ids = VKJsonArray(block, @"video_ids");
        if (ids.count == 0) continue;

        NSMutableArray *found = [NSMutableArray array];

        for (NSUInteger k = 0; k < ids.count; k++) {
            id key = [ids objectAtIndex:k];
            if (![key isKindOfClass:[NSString class]]) continue;
            if (![self firstTime:key]) continue;

            VKAttachment *video = [self videoFrom:[byId objectForKey:key]];
            if (video != nil) [found addObject:video];
        }

        if (found.count == 0) continue;

        [self addHeader:[self titleOf:block] into:rows];
        [rows addObjectsFromArray:found];
    }

    // Блоки бывают и такие, каких разбор не знает (подборки-галереи,
    // например). Но записи в ответе при этом есть, и показать их лучше,
    // чем оставить экран пустым.
    if (rows.count == 0 && videos.count > 0) {
        for (NSUInteger i = 0; i < videos.count; i++) {
            NSDictionary *body = VKJsonDictionaryAt(videos, i);

            NSString *key = [NSString stringWithFormat:@"%lld_%lld",
                             VKJsonLongLong(body, @"owner_id"), VKJsonLongLong(body, @"id")];
            if (![self firstTime:key]) continue;

            VKAttachment *video = [self videoFrom:body];
            if (video != nil) [rows addObject:video];
        }
    }

    return rows;
}

/**
 * Заголовок блока — если он и правда новый.
 *
 * Два одинаковых заголовка подряд означают один и тот же блок, пришедший
 * второй раз: так и получалась «История просмотров», повторённая перед
 * каждой подгруженной страницей. Заголовок, совпадающий с названием
 * самого экрана, тоже не нужен — человек и так видит его в полосе
 * сверху.
 */
- (void)addHeader:(NSString *)title into:(NSMutableArray *)rows {
    if (title.length == 0) return;
    if ([title isEqualToString:_lastHeader]) return;
    if ([title isEqualToString:self.title]) return;

    _lastHeader = [title copy];
    [rows addObject:title];
}

/// Первый ли раз мы видим эту запись (альбом, ссылку) в этом списке.
- (BOOL)firstTime:(NSString *)key {
    if (key.length == 0) return YES;
    if (_seen == nil) _seen = [NSMutableSet set];

    if ([_seen containsObject:key]) return NO;

    [_seen addObject:key];
    return YES;
}

/**
 * Название блока — если оно вообще есть.
 *
 * Своих заголовков у блоков в ответе нет ни у одного: `layout` — это вид
 * раскладки (`{"name": "large_list"}`), а не имя. Имя есть только
 * у раздела целиком (`section.title`), и оно уже стоит в полосе сверху.
 *
 * Поэтому имя блока берётся из его адреса — и только из него. Адреса
 * такие: /video/history, /video/my/bookmarks, /video/my/liked,
 * /video/@кто-то/albums, /uploaded, /added. Блок без адреса остаётся
 * без заголовка: придумать ему имя — значит соврать, а «Видеозаписи»
 * шестью строками подряд не объясняет ничего.
 *
 * Здесь же был разобранный случай: `rangeOfString:` спрашивали у пустого
 * адреса. Сообщение к nil возвращает обнулённый NSRange, а `location`
 * у него — ноль, и это не NSNotFound. Условие срабатывало на каждом
 * безымянном блоке, и «История просмотров» оказывалась в любой категории
 * столько раз, сколько в ней блоков.
 */
- (NSString *)titleOf:(NSDictionary *)block {
    NSString *title = VKJsonString(VKJsonDictionary(block, @"layout"), @"title");
    if (title.length > 0) return title;

    NSString *url = VKJsonString(block, @"url");
    if (url.length == 0) return nil;

    // Названия — словами самого ВКонтакте, как они стоят в `section.title`
    // у этих же страниц: «История просмотра», а не «История просмотров».
    if ([url rangeOfString:@"/history"].location != NSNotFound) return @"История просмотра";
    if ([url rangeOfString:@"/bookmarks"].location != NSNotFound) return @"Смотреть позже";
    if ([url rangeOfString:@"/liked"].location != NSNotFound) return @"Мне понравилось";
    if ([url rangeOfString:@"/albums"].location != NSNotFound) return @"Мои плейлисты";
    if ([url rangeOfString:@"/uploaded"].location != NSNotFound) return @"Загруженные";
    if ([url rangeOfString:@"/added"].location != NSNotFound) return @"Добавленные";

    return nil;
}

/// Подстраницы раздела: название и адрес, по которому их открывать.
- (NSArray *)linksFrom:(NSArray *)links ids:(NSArray *)ids {
    NSMutableDictionary *byId = [NSMutableDictionary dictionary];

    for (NSUInteger i = 0; i < links.count; i++) {
        NSDictionary *body = VKJsonDictionaryAt(links, i);
        NSString *identifier = VKJsonString(body, @"id");

        if (identifier.length > 0) [byId setObject:body forKey:identifier];
    }

    NSMutableArray *rows = [NSMutableArray array];

    for (NSUInteger i = 0; i < ids.count; i++) {
        id key = [ids objectAtIndex:i];
        if (![key isKindOfClass:[NSString class]]) continue;

        NSDictionary *body = [byId objectForKey:key];

        NSString *title = VKJsonString(body, @"title");
        NSString *address = VKJsonString(body, @"url");

        if (title.length == 0 || address.length == 0) continue;
        if (![self firstTime:[@"link:" stringByAppendingString:address]]) continue;

        [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                         @"link", @"kind", title, @"title", address, @"url", nil]];
    }

    return rows;
}

/// Альбомы раздела: название и число записей. `ids` — те, на которые
/// ссылается блок; пустой список значит «все», как отвечали прежние
/// версии API.
- (NSArray *)albumsFrom:(NSArray *)albums ids:(NSArray *)ids {
    NSMutableArray *rows = [NSMutableArray array];

    for (NSUInteger i = 0; i < albums.count; i++) {
        NSDictionary *body = VKJsonDictionaryAt(albums, i);

        NSString *key = [NSString stringWithFormat:@"%lld_%lld",
                         VKJsonLongLong(body, @"owner_id"), VKJsonLongLong(body, @"id")];

        if (ids.count > 0 && ![ids containsObject:key]) continue;
        if (![self firstTime:[@"album:" stringByAppendingString:key]]) continue;

        NSString *title = VKJsonString(body, @"title");
        if (title.length == 0) continue;

        NSInteger count = VKJsonInteger(body, @"count");

        [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                         @"album", @"kind",
                         title, @"title",
                         [NSNumber numberWithLongLong:VKJsonLongLong(body, @"owner_id")], @"owner",
                         [NSNumber numberWithLongLong:VKJsonLongLong(body, @"id")], @"album",
                         [NSNumber numberWithInteger:count], @"count", nil]];
    }

    return rows;
}

- (VKAttachment *)videoFrom:(NSDictionary *)body {
    if (body == nil) return nil;

    // Недоступные записи в каталог попадают наравне с прочими: у них
    // нет ни длительности, ни картинки, а вместо названия стоит
    // «Видео недоступно». Показывать такое строкой в списке незачем —
    // нажать на неё всё равно нельзя.
    if (VKJsonDictionary(body, @"restriction") != nil) return nil;
    if (VKJsonInteger(body, @"duration") <= 0) return nil;

    NSDictionary *wrapper = [NSDictionary dictionaryWithObjectsAndKeys:
                             @"video", @"type", body, @"video", nil];

    NSArray *parsed = [VKAttachment attachmentsFromJson:[NSArray arrayWithObject:wrapper]];
    if (parsed.count == 0) return nil;

    VKAttachment *video = [parsed objectAtIndex:0];
    if (video.title.length == 0) return nil;

    NSInteger views = VKJsonInteger(body, @"views");
    video.subtitle = views > 0
        ? [NSString stringWithFormat:@"%@ %@", VKFormatCount(views),
           VKPlural(views, @"просмотр", @"просмотра", @"просмотров")]
        : @"";

    return video;
}

- (NSString *)describe:(id)response {
    if (![response isKindOfClass:[NSDictionary class]]) return @"не словарь";

    NSMutableArray *parts = [NSMutableArray array];

    for (NSString *key in [(NSDictionary *)response allKeys]) {
        id value = [(NSDictionary *)response objectForKey:key];

        if ([value isKindOfClass:[NSArray class]]) {
            [parts addObject:[NSString stringWithFormat:@"%@[%lu]", key,
                              (unsigned long)[(NSArray *)value count]]];
        } else if ([value isKindOfClass:[NSDictionary class]]) {
            // Пробел перед скобкой не для красоты: без него в строке
            // получается «@{», а проверка на iOS 5 (tools/check-ios5.py)
            // принимает это за литерал словаря из iOS 6.
            [parts addObject:[NSString stringWithFormat:@"%@ {%@}", key,
                              [[(NSDictionary *)value allKeys] componentsJoinedByString:@","]]];
        } else {
            [parts addObject:key];
        }
    }

    return [parts componentsJoinedByString:@" "];
}

#pragma mark - Таблица

/// В списке вперемешку заголовки и записи, и высота у них разная.
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    id item = [self.items objectAtIndex:indexPath.row];

    if ([item isKindOfClass:[VKAttachment class]]) return VKCatalogRowHeight;
    if ([item isKindOfClass:[NSDictionary class]]) return 48.0;

    return VKCatalogHeaderHeight;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    id item = [self.items objectAtIndex:indexPath.row];

    if ([item isKindOfClass:[VKAttachment class]]) {
        return [self videoCellWith:item in:tableView];
    }

    if ([item isKindOfClass:[NSDictionary class]]) {
        NSString *kind = [item objectForKey:@"kind"];

        if ([kind isEqualToString:@"album"]) return [self albumCellWith:item in:tableView];
        if ([kind isEqualToString:@"link"]) return [self linkCellWith:item in:tableView];
    }

    return [self headerCellWith:item in:tableView];
}

- (UITableViewCell *)linkCellWith:(NSDictionary *)link in:(UITableView *)tableView {
    static NSString *identifier = @"link";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];

    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];

        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
        cell.textLabel.textColor = [VKTheme primaryText];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }

    cell.textLabel.text = [link objectForKey:@"title"];

    return cell;
}

- (UITableViewCell *)albumCellWith:(NSDictionary *)album in:(UITableView *)tableView {
    static NSString *identifier = @"album";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];

    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                      reuseIdentifier:identifier];

        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
        cell.textLabel.textColor = [VKTheme primaryText];
        cell.detailTextLabel.font = [VKTheme subtitleFont];
        cell.detailTextLabel.textColor = [VKTheme secondaryText];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }

    NSInteger count = [[album objectForKey:@"count"] integerValue];

    cell.textLabel.text = [album objectForKey:@"title"];
    cell.detailTextLabel.text = count > 0
        ? [NSString stringWithFormat:@"%@ %@", VKFormatCount(count),
           VKPlural(count, @"запись", @"записи", @"записей")]
        : @"";

    return cell;
}

- (UITableViewCell *)headerCellWith:(NSString *)title in:(UITableView *)tableView {
    static NSString *identifier = @"header";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];

    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];

        cell.backgroundColor = [VKTheme pageBackground];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:13.0];
        cell.textLabel.textColor = [VKTheme secondaryText];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }

    cell.textLabel.text = [title uppercaseString];

    return cell;
}

- (UITableViewCell *)videoCellWith:(VKAttachment *)video in:(UITableView *)tableView {
    static NSString *identifier = @"video";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];

    UIImageView *thumb;
    UILabel *duration;
    UILabel *title;
    UILabel *subtitle;

    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];

        thumb = [[UIImageView alloc] initWithFrame:CGRectMake(12, 10, VKCatalogThumbWidth, 68)];
        thumb.contentMode = UIViewContentModeScaleAspectFill;
        thumb.clipsToBounds = YES;
        thumb.backgroundColor = [VKTheme placeholderBackground];
        thumb.tag = 1;
        [cell.contentView addSubview:thumb];

        duration = [[UILabel alloc] initWithFrame:
                    CGRectMake(12 + VKCatalogThumbWidth - 46, 58, 42, 16)];
        duration.font = [UIFont boldSystemFontOfSize:11.0];
        duration.textColor = [UIColor whiteColor];
        duration.textAlignment = NSTextAlignmentCenter;
        duration.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.6];
        duration.tag = 2;
        [cell.contentView addSubview:duration];

        title = [[UILabel alloc] initWithFrame:CGRectZero];
        title.backgroundColor = [UIColor clearColor];
        title.font = [UIFont systemFontOfSize:15.0];
        title.textColor = [VKTheme primaryText];
        title.numberOfLines = 2;
        title.tag = 3;
        [cell.contentView addSubview:title];

        subtitle = [[UILabel alloc] initWithFrame:CGRectZero];
        subtitle.backgroundColor = [UIColor clearColor];
        subtitle.font = [VKTheme subtitleFont];
        subtitle.textColor = [VKTheme secondaryText];
        subtitle.tag = 4;
        [cell.contentView addSubview:subtitle];
    } else {
        thumb = (UIImageView *)[cell.contentView viewWithTag:1];
        duration = (UILabel *)[cell.contentView viewWithTag:2];
        title = (UILabel *)[cell.contentView viewWithTag:3];
        subtitle = (UILabel *)[cell.contentView viewWithTag:4];
    }

    CGFloat left = 12 + VKCatalogThumbWidth + 12;
    CGFloat inner = tableView.bounds.size.width - left - 12;

    title.frame = CGRectMake(left, 12, inner, 40);
    subtitle.frame = CGRectMake(left, 54, inner, 18);

    title.text = video.title;
    subtitle.text = video.subtitle;
    duration.text = VKFormatDuration(video.duration);

    [VKImageLoader loadURL:video.previewURL intoImage:thumb placeholder:nil];

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    id item = [self.items objectAtIndex:indexPath.row];

    if ([item isKindOfClass:[VKAttachment class]]) {
        [VKVideoPlayer playAttachment:item from:self];
        return;
    }

    if (![item isKindOfClass:[NSDictionary class]]) return;

    NSString *kind = [item objectForKey:@"kind"];

    if ([kind isEqualToString:@"album"]) {
        VKVideoViewController *screen = [[VKVideoViewController alloc]
            initWithOwnerId:[[item objectForKey:@"owner"] longLongValue]
                    albumId:[[item objectForKey:@"album"] longLongValue]
                      title:[item objectForKey:@"title"]];

        [self.navigationController pushViewController:screen animated:YES];
        return;
    }

    if ([kind isEqualToString:@"link"]) {
        VKVideoSectionViewController *screen = [[VKVideoSectionViewController alloc]
            initWithLink:[item objectForKey:@"url"]
                   title:[item objectForKey:@"title"]];

        [self.navigationController pushViewController:screen animated:YES];
    }
}

@end
