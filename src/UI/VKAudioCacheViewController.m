//
//  VKAudioCacheViewController.m
//

#import "VKAudioCacheViewController.h"
#import "VKAttachment.h"
#import "VKMediaCache.h"
#import "VKAudioPlayer.h"
#import "VKTrackCell.h"
#import "VKMiniPlayerView.h"
#import "VKPlayerViewController.h"

@implementation VKAudioCacheViewController {
    VKMiniPlayerView *_mini;
}

- (id)init {
    self = [super init];
    if (self) {
        // Экран открыт вглубь: слева системная «назад», а не гамбургер.
        self.showsMenuButton = NO;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Скачанное";
    self.tableView.rowHeight = [VKTrackCell height];

    _mini = [[VKMiniPlayerView alloc] initWithFrame:
             CGRectMake(0, self.view.bounds.size.height - [VKMiniPlayerView height],
                        self.view.bounds.size.width, [VKMiniPlayerView height])];

    __weak VKAudioCacheViewController *weakSelf = self;

    _mini.onOpen = ^{
        VKAudioCacheViewController *screen = weakSelf;
        if (screen == nil) return;

        [screen.navigationController pushViewController:
            [[VKPlayerViewController alloc] init] animated:YES];
    };

    [self.view addSubview:_mini];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playerChanged)
                                                 name:VKAudioPlayerChangedNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];

    CGFloat height = [VKMiniPlayerView height];

    _mini.frame = CGRectMake(0, self.view.bounds.size.height - height,
                             self.view.bounds.size.width, height);

    UIEdgeInsets insets = self.tableView.contentInset;
    CGFloat bottom = _mini.hidden ? 0.0 : height;

    if (insets.bottom != bottom) {
        insets.bottom = bottom;
        self.tableView.contentInset = insets;
        self.tableView.scrollIndicatorInsets = insets;
    }
}

- (void)playerChanged {
    [self.tableView reloadData];
    [self viewWillLayoutSubviews];
}

#pragma mark - Данные

/// Список местный и целиком: страницами его брать неоткуда, а описи
/// в тысячу песен не бывает.
- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    if (offset > 0) {
        completion([NSArray array], NO, nil);
        return;
    }

    completion([VKMediaCache storedOfKind:VKMediaKindAudio], NO, nil);
}

- (void)itemsDidChange {
    [[VKAudioPlayer shared] setQueue:self.items];
}

- (NSString *)emptyMessage {
    return @"Скачанного нет. Нажмите «Скачать» на странице плеера";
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

    [[VKAudioPlayer shared] playAttachment:[self.items objectAtIndex:indexPath.row]];
}

#pragma mark - Удаление

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView
        commitEditingStyle:(UITableViewCellEditingStyle)style
         forRowAtIndexPath:(NSIndexPath *)indexPath {

    if (style != UITableViewCellEditingStyleDelete) return;
    if (indexPath.row >= (NSInteger)self.items.count) return;

    VKAttachment *track = [self.items objectAtIndex:indexPath.row];

    [VKMediaCache removeKind:VKMediaKindAudio attachment:track];
    [self.items removeObjectAtIndex:indexPath.row];

    [tableView deleteRowsAtIndexPaths:[NSArray arrayWithObject:indexPath]
                     withRowAnimation:UITableViewRowAnimationAutomatic];

    [self itemsDidChange];
}

@end
