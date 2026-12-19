//
//  VKAudioViewController.m
//

#import "VKAudioViewController.h"
#import "VKAttachment.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKTrackCell.h"
#import "VKFormat.h"
#import "VKAudioPlayer.h"
#import "VKAuth.h"
#import "VKMiniPlayerView.h"
#import "VKPlayerViewController.h"
#import "VKSearchField.h"
#import "VKAudioCacheViewController.h"

@implementation VKAudioViewController {
    long long _ownerId;
    VKMiniPlayerView *_mini;

    VKSearchField *_search;
    NSString *_query;           // пусто — обычный список
}

- (id)initWithOwnerId:(long long)ownerId {
    self = [super init];
    if (self) {
        _ownerId = ownerId;
        self.pageSize = 50;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Музыка";
    self.tableView.rowHeight = [VKTrackCell height];

    // Путь к скачанному — отсюда: список с сервера без сети не придёт,
    // а скачанное лежит на устройстве и играет всегда.
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Скачанное"
                                         style:UIBarButtonItemStyleBordered
                                        target:self
                                        action:@selector(openCache)];

    // Полоса поиска живёт шапкой таблицы: так она уезжает вместе
    // со списком и не занимает место, когда не нужна.
    _search = [[VKSearchField alloc] initWithFrame:
               CGRectMake(0, 0, self.view.bounds.size.width, [VKSearchField height])];

    __weak VKAudioViewController *searching = self;
    _search.onQuery = ^(NSString *query) { [searching searchFor:query]; };

    self.tableView.tableHeaderView = _search;

    // Полоса плеера внизу экрана: пока что-то играет, она видна всегда,
    // и по нажатию открывается страница плеера.
    _mini = [[VKMiniPlayerView alloc] initWithFrame:
             CGRectMake(0, self.view.bounds.size.height - [VKMiniPlayerView height],
                        self.view.bounds.size.width, [VKMiniPlayerView height])];

    __weak VKAudioViewController *weakSelf = self;

    _mini.onOpen = ^{
        VKAudioViewController *screen = weakSelf;
        if (screen == nil) return;

        [screen.navigationController pushViewController:
            [[VKPlayerViewController alloc] init] animated:YES];
    };

    [self.view addSubview:_mini];

    // Строка, которая играет, помечена другим значком — без этого она
    // так и осталась бы с треугольником.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playerChanged)
                                                 name:VKAudioPlayerChangedNotification
                                               object:nil];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    CGFloat height = [VKMiniPlayerView height];

    _mini.frame = CGRectMake(0, self.view.bounds.size.height - height,
                             self.view.bounds.size.width, height);

    // Под полосой плеера остаётся место: иначе последняя песня в списке
    // прячется под ней, и до неё не добраться.
    UIEdgeInsets insets = self.tableView.contentInset;
    CGFloat bottom = _mini.hidden ? 0.0 : height;

    if (insets.bottom != bottom) {
        insets.bottom = bottom;
        self.tableView.contentInset = insets;
        self.tableView.scrollIndicatorInsets = insets;
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    // Со страницы плеера и из скачанного можно вернуться с новой отметкой
    // «скачано» — перерисовываем строки.
    [self.tableView reloadData];
}

- (void)openCache {
    [self.navigationController pushViewController:
        [[VKAudioCacheViewController alloc] init] animated:YES];
}

- (void)playerChanged {
    [self.tableView reloadData];
    [self viewWillLayoutSubviews];
}

#pragma mark - Поиск

- (void)searchFor:(NSString *)query {
    NSString *clean = [query stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if ([clean isEqualToString:_query] || (clean.length == 0 && _query.length == 0)) return;

    _query = clean.length > 0 ? clean : nil;
    [self reload];
}

#pragma mark - Данные

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)offset] forKey:@"offset"];

    NSString *method = @"audio.get";

    if (_query.length > 0) {
        method = @"audio.search";
        [params setObject:_query forKey:@"q"];

        // Исправление опечаток и «похожие» — то же, что делает само
        // приложение ВКонтакте: без них поиск по слуху почти не работает.
        [params setObject:@"1" forKey:@"auto_complete"];
        [params setObject:@"1" forKey:@"search_own"];
    } else {
        [params setObject:[NSString stringWithFormat:@"%lld", _ownerId] forKey:@"owner_id"];
    }

    [[VKApi shared] call:method params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            // Музыка — единственный раздел, где отказ в доступе обычное дело:
            // ВКонтакте отдаёт её не всякому приложению, и об этом лучше
            // сказать прямо.
            if (error != nil && error.code == 201) {
                completion(nil, NO, [NSError errorWithDomain:error.domain
                                                        code:error.code
                                                    userInfo:[NSDictionary
                    dictionaryWithObject:@"ВКонтакте не отдаёт музыку этому приложению"
                                  forKey:NSLocalizedDescriptionKey]]);
                return;
            }

            completion(nil, NO, error);
            return;
        }

        NSArray *items = VKJsonArray(response, @"items");
        NSMutableArray *tracks = [NSMutableArray array];

        for (NSUInteger i = 0; i < items.count; i++) {
            NSDictionary *body = VKJsonDictionaryAt(items, i);
            if (body == nil) continue;

            NSDictionary *wrapper = [NSDictionary dictionaryWithObjectsAndKeys:
                                     @"audio", @"type", body, @"audio", nil];

            NSArray *parsed = [VKAttachment attachmentsFromJson:
                               [NSArray arrayWithObject:wrapper]];
            if (parsed.count > 0) [tracks addObject:[parsed objectAtIndex:0]];
        }

        /*
         * Плейлист вместо mp3 — примета необновлённого токена.
         *
         * Приём взят у vk4me-client: он смотрит в ответ, и если там
         * index.m3u8, обновляет токен и повторяет запрос. Обновлённому
         * токену ВКонтакте отдаёт прямые ссылки, и музыка начинает
         * играть сразу, без сборки плейлиста из кусков (см. VKHls.h).
         */
        VKAttachment *first = tracks.count > 0 ? [tracks objectAtIndex:0] : nil;

        if ([first.url rangeOfString:@"index.m3u8"].location != NSNotFound
            && ![VKAuth audioTokenRefreshed]) {

            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                BOOL refreshed = [VKAuth refreshAudioToken];

                dispatch_async(dispatch_get_main_queue(), ^{
                    if (refreshed) {
                        [self fetchFromOffset:offset completion:completion];
                    } else {
                        NSInteger total = VKJsonInteger(response, @"count");
                        completion(tracks, offset + (NSInteger)tracks.count < total, nil);
                    }
                });
            });

            return;
        }

        NSInteger total = VKJsonInteger(response, @"count");
        completion(tracks, offset + (NSInteger)tracks.count < total, nil);
    }];
}

- (void)itemsDidChange {
    // Плееру отдаётся весь список: по концу песни он берёт следующую.
    [[VKAudioPlayer shared] setQueue:self.items];
}

- (NSString *)emptyMessage {
    if (_query.length > 0) return @"Ничего не нашлось";
    return @"Музыки нет";
}

#pragma mark - Таблица

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"track";

    VKTrackCell *cell = (VKTrackCell *)[tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKTrackCell alloc] initWithStyle:UITableViewCellStyleDefault
                                  reuseIdentifier:identifier];
    }

    VKAttachment *track = [self.items objectAtIndex:indexPath.row];

    VKAudioPlayer *player = [VKAudioPlayer shared];
    BOOL current = [player isCurrent:track];

    [cell fillWithTrack:track
                playing:(current && player.playing)
                 paused:(current && !player.playing)];

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    VKAttachment *track = [self.items objectAtIndex:indexPath.row];

    /*
     * Закрытая запись не заиграет никогда, и молчать об этом нельзя.
     *
     * Ссылки на неё ВКонтакте не даёт вовсе: запись закрыта по требованию
     * правообладателя — целиком или в отдельных странах. Без объяснения
     * это выглядит поломкой приложения, а не решением звукозаписывающей
     * компании.
     */
    if (track.restricted) {
        UIAlertView *alert = [[UIAlertView alloc]
            initWithTitle:@"Запись недоступна"
                  message:@"Правообладатель закрыл её для прослушивания, "
                           "и ВКонтакте не отдаёт ссылку. Это ограничение "
                           "самой записи, а не приложения."
                 delegate:nil
        cancelButtonTitle:@"Понятно"
        otherButtonTitles:nil];

        [alert show];
        return;
    }

    [[VKAudioPlayer shared] playAttachment:track];
}

@end
