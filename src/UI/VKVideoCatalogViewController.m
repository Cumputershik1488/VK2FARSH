//
//  VKVideoCatalogViewController.m
//

#import "VKVideoCatalogViewController.h"
#import "VKAttachment.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"

extern const CGFloat VKCatalogRowHeight;
extern const CGFloat VKCatalogHeaderHeight;

/// Ключи, под которыми раздел лежит в нашем списке строк.
static NSString *const VKCatalogSectionId = @"id";
static NSString *const VKCatalogSectionTitle = @"title";
static NSString *const VKCatalogSectionLink = @"url";

@implementation VKVideoCatalogViewController

- (id)init {
    self = [super initWithSection:nil title:@"Каталог"];
    if (self) {
        self.pageSize = 0;
    }
    return self;
}

#pragma mark - Данные

/**
 * Оглавление каталога.
 *
 * Если нового каталога приложению не дают, остаётся прежний
 * `video.getCatalog`: он отвечает сразу разделами с записями, и тогда
 * этот экран показывает их так же, как показывал бы раздел.
 */
- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    if (offset > 0) {
        completion([NSArray array], NO, nil);
        return;
    }

    [self askCatalogWithVersion:[VKVideoSectionViewController catalogVersion]
                     completion:completion];
}

/**
 * Оглавление у нужной версии API.
 *
 * На общей для приложения 5.131 каталог отдаёт четыре раздела, а на новой —
 * столько же, сколько видит настоящее приложение. Если новая версия
 * почему-то откажет, спрашиваем по-старому: лучше четыре раздела,
 * чем пустой экран.
 */
- (void)askCatalogWithVersion:(NSString *)version
                   completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:@"1" forKey:@"need_blocks"];
    if (version.length > 0) [params setObject:version forKey:@"v"];

    [[VKApi shared] call:@"catalog.getVideo" params:params completion:^(id response, NSError *error) {
        if (error != nil) {
            NSLog(@"[VK2U/каталог] catalog.getVideo (v=%@) отказал: %@",
                  version.length > 0 ? version : @"общая", [VKApi describeError:error]);

            if (version.length > 0) {
                [self askCatalogWithVersion:nil completion:completion];
                return;
            }

            [self fetchOldCatalog:completion];
            return;
        }

        NSArray *sections = [self sectionsFrom:response];

        if (sections.count > 0) {
            NSMutableArray *titles = [NSMutableArray array];
            NSUInteger withLinks = 0;

            for (NSUInteger i = 0; i < sections.count; i++) {
                NSDictionary *row = [sections objectAtIndex:i];

                [titles addObject:[row objectForKey:VKCatalogSectionTitle]];
                if ([row objectForKey:VKCatalogSectionLink] != nil) withLinks++;
            }

            NSLog(@"[VK2U/каталог] разделов: %lu (с адресом: %lu) — %@",
                  (unsigned long)sections.count, (unsigned long)withLinks,
                  [titles componentsJoinedByString:@", "]);

            completion(sections, NO, nil);
            return;
        }

        if (version.length > 0) {
            [self askCatalogWithVersion:nil completion:completion];
            return;
        }

        NSLog(@"[VK2U/каталог] оглавления нет (%@), пробую video.getCatalog",
              [self describe:response]);

        [self fetchOldCatalog:completion];
    }];
}

/**
 * Разделы каталога: адрес, номер и название.
 *
 * Адрес важнее номера. Номер раздела — непрозрачная строка на семь
 * десятков знаков, выданная вместе с этим самым ответом, и живёт она
 * недолго; сервер, не узнав её, молча отдаёт раздел по умолчанию —
 * «Мои», — и тогда в каждой категории оказывается история просмотра
 * и ничего больше.
 *
 * Адрес же постоянный и человеческий: /video/politics, /video/trends,
 * /video/for_kids. По нему раздел спрашивается так же (`url` вместо
 * `section_id`) — этим путём у нас уже открываются подстраницы.
 * Адреса видны и в самом ответе: в хлебных крошках каждого раздела
 * стоит ссылка на его корень.
 *
 * Безымянные разделы пропускаем — строка без надписи в списке
 * бессмысленна.
 */
- (NSArray *)sectionsFrom:(id)response {
    NSDictionary *catalog = VKJsonDictionary(response, @"catalog");
    NSArray *items = VKJsonArray(catalog, @"sections");

    NSMutableArray *sections = [NSMutableArray array];

    for (NSUInteger i = 0; i < items.count; i++) {
        NSDictionary *body = VKJsonDictionaryAt(items, i);

        NSString *identifier = VKJsonString(body, @"id");
        NSString *title = VKJsonString(body, @"title");
        NSString *link = VKJsonString(body, @"url");

        if (title.length == 0) continue;
        if (identifier.length == 0 && link.length == 0) continue;

        NSMutableDictionary *row = [NSMutableDictionary dictionary];
        [row setObject:title forKey:VKCatalogSectionTitle];

        if (identifier.length > 0) [row setObject:identifier forKey:VKCatalogSectionId];
        if (link.length > 0) [row setObject:link forKey:VKCatalogSectionLink];

        [sections addObject:row];
    }

    return sections;
}

/// Прежний способ: разделы приходят готовыми, каждый со своими записями.
- (void)fetchOldCatalog:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:@"10" forKey:@"count"];
    [params setObject:@"10" forKey:@"items_count"];
    [params setObject:@"1" forKey:@"extended"];

    [[VKApi shared] call:@"video.getCatalog" params:params completion:^(id response, NSError *error) {
        NSArray *sections = VKJsonArray(response, @"items");

        if (sections.count == 0) {
            NSLog(@"[VK2U/каталог] video.getCatalog тоже пуст: %@",
                  error != nil ? [VKApi describeError:error] : [self describe:response]);

            completion(nil, NO, error);
            return;
        }

        NSMutableArray *rows = [NSMutableArray array];

        for (NSUInteger i = 0; i < sections.count; i++) {
            NSDictionary *section = VKJsonDictionaryAt(sections, i);

            NSString *title = VKJsonString(section, @"name");
            NSArray *items = VKJsonArray(section, @"items");

            NSMutableArray *videos = [NSMutableArray array];

            for (NSUInteger k = 0; k < items.count; k++) {
                VKAttachment *video = [self videoFrom:VKJsonDictionaryAt(items, k)];
                if (video != nil) [videos addObject:video];
            }

            if (videos.count == 0) continue;

            if (title.length > 0) [rows addObject:title];
            [rows addObjectsFromArray:videos];
        }

        completion(rows, NO, nil);
    }];
}

- (NSString *)emptyMessage {
    return @"Каталог не открылся";
}

#pragma mark - Таблица

/// Строка оглавления — словарь без поля `kind`: у альбомов и подстраниц,
/// которые рисует предок, оно есть, и путать их нельзя.
- (BOOL)isSectionRow:(id)item {
    return [item isKindOfClass:[NSDictionary class]] && [item objectForKey:@"kind"] == nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    id item = [self.items objectAtIndex:indexPath.row];

    // Раздел — обычная строка списка; записи, заголовки, альбомы
    // и ссылки считает предок.
    if ([self isSectionRow:item]) return 48.0;

    return [super tableView:tableView heightForRowAtIndexPath:indexPath];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    id item = [self.items objectAtIndex:indexPath.row];

    if (![self isSectionRow:item]) {
        return [super tableView:tableView cellForRowAtIndexPath:indexPath];
    }

    static NSString *identifier = @"section";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];

    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];

        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
        cell.textLabel.textColor = [VKTheme primaryText];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }

    cell.textLabel.text = [item objectForKey:VKCatalogSectionTitle];

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    id item = [self.items objectAtIndex:indexPath.row];

    if (![self isSectionRow:item]) {
        [super tableView:tableView didSelectRowAtIndexPath:indexPath];
        return;
    }

    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    NSString *title = [item objectForKey:VKCatalogSectionTitle];
    NSString *link = [item objectForKey:VKCatalogSectionLink];

    // Отдаём и номер, и адрес: какой из них примет сервер, выясняется
    // только на месте — см. «способы спросить» в VKVideoSectionViewController.
    VKVideoSectionViewController *section = [[VKVideoSectionViewController alloc]
        initWithSection:[item objectForKey:VKCatalogSectionId]
                   link:link
                  title:title];

    [self.navigationController pushViewController:section animated:YES];
}

@end
