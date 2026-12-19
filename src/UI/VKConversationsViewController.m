//
//  VKConversationsViewController.m
//

#import "VKConversationsViewController.h"
#import "VKConversationCell.h"
#import "VKChatViewController.h"
#import "VKConversation.h"
#import "VKMessage.h"
#import "VKUser.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKLongPoll.h"
#import "VKTheme.h"
#import "VKIcons.h"

@implementation VKConversationsViewController

/// В духе iOS 6 разделитель нарисован в подложке строки (см. VKTheme,
/// listRowHighlighted:height:) — таблица своего не рисует, иначе их два.
- (void)applyRowStyle {
    if ([VKTheme skeuomorphic]) {
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    }
}

/// Строки в духе iOS 6 здесь не общие: у диалогов своя подложка — с подсветкой непрочитанного.
- (BOOL)usesRowStyle {
    return NO;
}

- (void)viewDidLoad {
    self.pageSize = 40;

    [super viewDidLoad];

    self.title = @"Сообщения";
    self.tableView.rowHeight = [VKConversationCell height];
    [self applyRowStyle];

    // Новое сообщение перечитывает список целиком, и это осознанно.
    // Собрать строку из события LongPoll можно, но в ней не будет ни
    // аватарки автора, ни разбора вложений, ни правильного порядка бесед —
    // а перечитывание сорока диалогов на живом соединении занимает
    // десятые доли секунды.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(messageArrived:)
                                                 name:VKLongPollMessageNotification
                                               object:nil];

    // Удаление, правка, прочтение и очистка меняют и список диалогов:
    // последняя строка в нём — это как раз то, что могли удалить.
    NSArray *names = [NSArray arrayWithObjects:
                      VKLongPollMessageDeletedNotification,
                      VKLongPollMessageEditedNotification,
                      VKLongPollReadNotification,
                      VKLongPollChatClearedNotification, nil];

    for (NSUInteger i = 0; i < names.count; i++) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(conversationsChanged)
                                                     name:[names objectAtIndex:i]
                                                   object:nil];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)messageArrived:(NSNotification *)notification {
    // Только когда экран на виду: перечитывать список, лежащий под другим
    // экраном, незачем — он всё равно обновится при возвращении.
    if (self.view.window == nil) return;
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    // Возвращаясь из переписки, список должен показать её прочитанной.
    if (self.items.count > 0) [self reload];
}

#pragma mark - Данные

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:@"all" forKey:@"filter"];
    [params setObject:@"1" forKey:@"extended"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)offset] forKey:@"offset"];

    [[VKApi shared] call:@"messages.getConversations"
                  params:params
              completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        NSArray *conversations = [VKConversation conversationsFromResponse:response];
        NSInteger total = VKJsonInteger(response, @"count");

        completion(conversations, offset + (NSInteger)conversations.count < total, nil);
    }];
}

/// Перечитываем список, но не чаще раза в пару секунд: за один обмен
/// длинный опрос присылает десяток событий, и каждое просило бы свой
/// запрос к серверу.
- (void)conversationsChanged {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(reload)
                                               object:nil];

    [self performSelector:@selector(reload) withObject:nil afterDelay:2.0];
}

- (NSString *)emptyMessage {
    return @"Сообщений пока нет";
}

#pragma mark - Таблица

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"conversation";

    VKConversationCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKConversationCell alloc] initWithStyle:UITableViewCellStyleDefault
                                         reuseIdentifier:identifier];
    }

    [cell fillWithConversation:[self.items objectAtIndex:indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    VKConversation *conversation = [self.items objectAtIndex:indexPath.row];

    if (self.onPick != nil) {
        self.onPick(conversation);
        return;
    }

    VKChatViewController *chat = [[VKChatViewController alloc]
                                  initWithPeerId:conversation.peerId
                                           title:conversation.title
                                           photo:conversation.photo];

    [self.navigationController pushViewController:chat animated:YES];
}

@end
