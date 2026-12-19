//
//  VKChatViewController.m
//

#import "VKChatViewController.h"
#import "VKMessageCell.h"
#import "VKMessage.h"
#import "VKUser.h"
#import "VKAttachment.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKLongPoll.h"
#import "VKTheme.h"
#import "VKNavigationController.h"
#import "VKIcons.h"
#import "VKImageLoader.h"
#import "VKFormat.h"
#import "VKSession.h"
#import "VKSettings.h"
#import "VKPhotoViewerController.h"
#import "VKAudioPlayer.h"
#import "VKVideoPlayer.h"
#import "VKAttachmentOpener.h"
#import "VKConversationsViewController.h"
#import "VKConversation.h"
#import "VKProfileViewController.h"

static const CGFloat VKInputMinHeight = 46.0;
static const CGFloat VKInputMaxHeight = 120.0;
static const NSInteger VKChatPageSize = 40;

@interface VKChatViewController () <UITableViewDataSource, UITableViewDelegate,
                                   UITextViewDelegate, UIActionSheetDelegate>
@end

/// Высота полосы «отвечаем на…» над полем ввода.
static const CGFloat VKReplyBarHeight = 40.0;

@implementation VKChatViewController {
    long long _peerId;
    NSString *_peerTitle;
    NSString *_peerPhoto;

    UITableView *_table;
    UIView *_inputBar;
    UITextView *_input;
    UILabel *_placeholder;
    UIButton *_sendButton;
    UIButton *_attachButton;
    UIActivityIndicatorView *_spinner;
    UILabel *_emptyLabel;

    NSMutableArray *_messages;          // от старых к новым, подряд
    NSMutableDictionary *_peers;        // номер → VKUser

    // Те же сообщения, разложенные по дням: каждый день — раздел таблицы
    // с заголовком-плашкой. Раздел на день, а не строка-разделитель,
    // потому что UITableView умеет держать заголовок раздела приклеенным
    // к верху при прокрутке — ровно так это и выглядит во ВКонтакте.
    NSMutableArray *_days;              // массив массивов VKMessage
    NSMutableArray *_dayTitles;

    BOOL _loading;
    BOOL _hasMore;
    BOOL _isGroupChat;

    // Долгое нажатие по сообщению: меню и то, что из него вышло.
    VKMessage *_menuMessage;
    VKMessage *_replyTo;

    UIActionSheet *_menuSheet;
    UIActionSheet *_deleteSheet;

    UIView *_replyBar;
    UILabel *_replyLabel;

    CGFloat _keyboardHeight;
}

- (id)initWithPeerId:(long long)peerId title:(NSString *)title photo:(NSString *)photo {
    self = [super init];
    if (self) {
        _peerId = peerId;
        _peerTitle = [title copy];
        _peerPhoto = [photo copy];
        _isGroupChat = peerId > 2000000000;
        _messages = [NSMutableArray array];
        _peers = [NSMutableDictionary dictionary];
        _hasMore = YES;
    }
    return self;
}

#pragma mark - Сборка

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = [VKTheme chatBackground];
    self.title = _peerTitle;

    // Отступ сверху считаем сами — см. layoutForKeyboard. Если этого
    // не сказать, iOS 7+ добавит свой, и переписка начнётся с пустой полосы.
    if ([self respondsToSelector:@selector(setAutomaticallyAdjustsScrollViewInsets:)]) {
        self.automaticallyAdjustsScrollViewInsets = NO;
    }

    [self buildTitleView];

    _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self;
    _table.delegate = self;
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.backgroundColor = [VKTheme chatBackground];
    [self.view addSubview:_table];

    [self buildInputBar];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                UIActivityIndicatorViewStyleGray];
    [self.view addSubview:_spinner];

    _emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emptyLabel.text = @"Сообщений пока нет";
    _emptyLabel.font = [VKTheme subtitleFont];
    _emptyLabel.textColor = [VKTheme secondaryText];
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.backgroundColor = [UIColor clearColor];
    _emptyLabel.hidden = YES;
    [self.view addSubview:_emptyLabel];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];

    [center addObserver:self selector:@selector(keyboardWillChange:)
                   name:UIKeyboardWillShowNotification object:nil];
    [center addObserver:self selector:@selector(keyboardWillChange:)
                   name:UIKeyboardWillHideNotification object:nil];
    [center addObserver:self selector:@selector(messageArrived:)
                   name:VKLongPollMessageNotification object:nil];

    // Правки, удаления и прочтения приходят тем же длинным опросом.
    // Без них открытая переписка живёт прошлым: удалённое сообщение
    // остаётся на экране до перезахода.
    [center addObserver:self selector:@selector(messageEdited:)
                   name:VKLongPollMessageEditedNotification object:nil];
    [center addObserver:self selector:@selector(messageDeleted:)
                   name:VKLongPollMessageDeletedNotification object:nil];
    [center addObserver:self selector:@selector(messagesRead:)
                   name:VKLongPollReadNotification object:nil];
    [center addObserver:self selector:@selector(chatCleared:)
                   name:VKLongPollChatClearedNotification object:nil];

    [self loadHistoryOlder:NO];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

/// Заголовок как у ВКонтакте: аватарка, имя, под ним — когда был в сети.
- (void)buildTitleView {
    UIView *holder = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 200, 40)];

    UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectZero];
    avatar.contentMode = UIViewContentModeScaleAspectFill;
    avatar.clipsToBounds = YES;
    avatar.tag = 13;
    [VKImageLoader loadURL:_peerPhoto
                 intoImage:avatar
               placeholder:(_isGroupChat ? [VKTheme communityPlaceholder]
                                         : [VKTheme avatarPlaceholder])];
    [holder addSubview:avatar];

    UILabel *name = [[UILabel alloc] initWithFrame:CGRectZero];
    name.text = _peerTitle;
    name.font = [UIFont boldSystemFontOfSize:15.0];
    name.textColor = [UIColor whiteColor];
    name.backgroundColor = [UIColor clearColor];
    name.tag = 11;
    [VKTheme embossLabel:name onDark:YES];
    [holder addSubview:name];

    UILabel *presence = [[UILabel alloc] initWithFrame:CGRectZero];
    presence.font = [UIFont systemFontOfSize:11.0];
    presence.textColor = [UIColor colorWithWhite:1.0 alpha:0.75];
    presence.backgroundColor = [UIColor clearColor];
    presence.tag = 12;
    [VKTheme embossLabel:presence onDark:YES];
    [holder addSubview:presence];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(openPeerProfile)];
    [holder addGestureRecognizer:tap];

    self.navigationItem.titleView = holder;

    [self layoutTitleView];
}

/**
 * Раскладка шапки — по её содержимому, а не по круглым числам.
 *
 * Полоса заголовка ставит вид посередине по его же размеру. Пока размер
 * был записан как 200×40, а надписи внутри прижаты влево, посередине
 * оказывалась пустота справа от имени, а аватарка с именем уезжали
 * к левому краю — и выглядели сдвинутыми относительно друг друга.
 *
 * Теперь ширина считается по самой длинной надписи, и вся связка
 * «аватарка + имя» встаёт по центру целиком. Строки тоже расставлены
 * по-разному: с подписью о сети — двумя строками, без неё имя
 * посередине, иначе оно висит выше аватарки.
 */
- (void)layoutTitleView {
    UIView *holder = self.navigationItem.titleView;
    if (holder == nil) return;

    UIImageView *avatar = (UIImageView *)[holder viewWithTag:13];
    UILabel *name = (UILabel *)[holder viewWithTag:11];
    UILabel *presence = (UILabel *)[holder viewWithTag:12];

    const CGFloat side = 30.0;
    const CGFloat gap = 8.0;
    const CGFloat height = 36.0;

    // Больше полоса заголовка и не даст: по краям кнопка «назад»
    // и правая кнопка, а обрезанное имя лучше уехавшего за край.
    CGFloat limit = [self roomForTitle] - side - gap;

    CGSize nameSize = [name.text sizeWithFont:name.font];
    CGSize presenceSize = presence.text.length > 0
        ? [presence.text sizeWithFont:presence.font]
        : CGSizeZero;

    CGFloat text = MIN(MAX(nameSize.width, presenceSize.width), limit);
    if (text < 1.0) text = 1.0;

    CGSize wanted = CGSizeMake(side + gap + text, height);

    /*
     * Меняется только размер, а не рамка целиком.
     *
     * Раньше здесь ставилась рамка с началом в (0, 0) — и вместе с размером
     * сбрасывалось место, которое шапке выбрала полоса. Шапка прыгала
     * в левый угол, поверх «назад», и стояла там, пока полоса не разложит
     * её заново. Случалось это при каждой перекладке — в том числе когда
     * приходила строка «Был в сети…», — отсюда и «иногда уезжает обратно».
     *
     * Размер задаётся через bounds: центр при этом остаётся на месте,
     * а куда сдвинуть шапку при новом размере, решит полоса, которую мы
     * тут же просим разложиться. И только при настоящем изменении:
     * полоса перекладывает себя в ответ, и та же рамка гоняла бы её
     * по кругу.
     */
    if (!CGSizeEqualToSize(holder.bounds.size, wanted)) {
        holder.bounds = CGRectMake(0, 0, wanted.width, wanted.height);
        [self.navigationController.navigationBar setNeedsLayout];
    }

    avatar.frame = CGRectMake(0, (height - side) / 2.0, side, side);
    avatar.layer.cornerRadius = side / 2.0;

    if (presenceSize.width > 0) {
        name.frame = CGRectMake(side + gap, 1, text, 19);
        presence.frame = CGRectMake(side + gap, 20, text, 14);
    } else {
        name.frame = CGRectMake(side + gap, (height - 20) / 2.0, text, 20);
        presence.frame = CGRectZero;
    }
}

/**
 * Сколько места в полосе заголовка остаётся для заголовка.
 *
 * Считается заранее, по кнопкам этого экрана, а не по тому, что сейчас
 * лежит в полосе. Раньше мерилась сама полоса — и в первую секунду после
 * открытия переписки, пока шёл переход, в ней лежали кнопки и заголовок
 * уезжающего экрана, а своих ещё не было. Заголовок получал место
 * «на всю ширину», налезал на «назад» и вставал на место лишь со второй
 * раскладкой.
 *
 * Место — промежуток между кнопками слева и справа, а не удвоенное
 * расстояние от середины до ближней: заголовок, не помещающийся
 * посередине, полоса сдвигает к свободному краю.
 */
- (CGFloat)roomForTitle {
    UINavigationBar *bar = self.navigationController.navigationBar;

    CGFloat width = bar.bounds.size.width;
    if (width < 1.0) width = self.view.bounds.size.width;
    if (width < 1.0) width = [UIScreen mainScreen].bounds.size.width;

    CGFloat left = [self leftTaken];
    CGFloat right = [self takenBy:self.navigationItem.rightBarButtonItems];

    // Зазор от кнопок — по шесть точек с каждой стороны: столько же
    // оставляет и сама полоса у своих заголовков.
    CGFloat room = width - left - right - 12.0;

    return room > 60.0 ? room : MIN(width, 320.0) - 150.0;
}

/// Сколько занимают кнопки с одного края — вместе с полем от края экрана.
- (CGFloat)takenBy:(NSArray *)items {
    if (items.count == 0) return 0.0;

    CGFloat taken = [VKTheme barEdgeMargin];
    UIFont *font = [UIFont boldSystemFontOfSize:12.0];

    for (UIBarButtonItem *item in items) {
        if (item.customView != nil) {
            taken += item.customView.bounds.size.width;
        } else if (item.width != 0.0) {
            taken += item.width;               // пустой разделитель, и отрицательный тоже
        } else {
            taken += ceilf([item.title sizeWithFont:font].width) + 20.0;
        }
    }

    return taken;
}

/**
 * Левый край: свои кнопки — если они есть, иначе системная «назад»,
 * и её ширина оценивается по имени прошлого экрана тем же шрифтом,
 * каким её рисует система: на iOS 5–6 это капсула с жирной подписью,
 * с iOS 7 — стрелка и подпись обычным семнадцатым.
 */
- (CGFloat)leftTaken {
    NSArray *items = self.navigationItem.leftBarButtonItems;
    if (items.count > 0) return [self takenBy:items];

    NSArray *stack = self.navigationController.viewControllers;
    NSUInteger index = [stack indexOfObject:self];
    if (index == NSNotFound || index == 0) return 0.0;

    UIViewController *previous = [stack objectAtIndex:index - 1];

    NSString *title = previous.navigationItem.backBarButtonItem.title;
    if (title.length == 0) title = previous.navigationItem.title;
    if (title.length == 0) title = previous.title;
    if (title.length == 0) title = @"Назад";

    if ([VKTheme legacySystem]) {
        return [VKTheme barEdgeMargin]
             + ceilf([title sizeWithFont:[UIFont boldSystemFontOfSize:12.0]].width) + 22.0;
    }

    return 8.0 + 13.0 + 6.0 + ceilf([title sizeWithFont:[UIFont systemFontOfSize:17.0]].width);
}

- (void)openPeerProfile {
    if (_isGroupChat) return;

    VKProfileViewController *profile = [[VKProfileViewController alloc] initWithUserId:_peerId];
    [self.navigationController pushViewController:profile animated:YES];
}

- (void)buildInputBar {
    CGFloat width = self.view.bounds.size.width;

    _inputBar = [[UIView alloc] initWithFrame:
                 CGRectMake(0, self.view.bounds.size.height - VKInputMinHeight,
                            width, VKInputMinHeight)];
    _inputBar.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1.0];
    _inputBar.autoresizingMask = UIViewAutoresizingFlexibleWidth
                               | UIViewAutoresizingFlexibleTopMargin;

    UIImage *shade = [VKTheme composerBackground];

    if (shade != nil) {
        // В духе iOS 6 — светлый градиент с тёмной линией сверху. Картинкой,
        // растянутой по высоте: строка растёт вместе с текстом, и узор
        // цветом-картинкой повторялся бы полосами.
        UIImageView *under = [[UIImageView alloc] initWithImage:shade];
        under.frame = _inputBar.bounds;
        under.autoresizingMask = UIViewAutoresizingFlexibleWidth
                               | UIViewAutoresizingFlexibleHeight;
        [_inputBar addSubview:under];
    } else {
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 0.5)];
        line.backgroundColor = [VKTheme separator];
        line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [_inputBar addSubview:line];
    }

    _attachButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [_attachButton setImage:[VKIcons iconNamed:@"attach" size:24.0 color:[VKTheme secondaryText]]
                   forState:UIControlStateNormal];
    [_attachButton addTarget:self action:@selector(attachTapped)
            forControlEvents:UIControlEventTouchUpInside];
    [_inputBar addSubview:_attachButton];

    _input = [[UITextView alloc] initWithFrame:CGRectZero];
    _input.font = [UIFont systemFontOfSize:15.0];
    _input.delegate = self;
    _input.backgroundColor = [UIColor whiteColor];

    if ([VKTheme skeuomorphic]) {
        // Поле-капсула с серой рамкой, как в «Сообщениях» iOS 6.
        _input.layer.cornerRadius = 14.0;
        _input.layer.borderWidth = 1.0;
        _input.layer.borderColor = [UIColor colorWithWhite:0.62 alpha:1.0].CGColor;
    } else {
        _input.layer.cornerRadius = 4.0;
        _input.layer.borderWidth = 0.5;
        _input.layer.borderColor = [VKTheme separator].CGColor;
    }
    [_inputBar addSubview:_input];

    // Своя подсказка: у UITextView её нет вовсе — ни на iOS 5, ни сейчас.
    _placeholder = [[UILabel alloc] initWithFrame:CGRectZero];
    _placeholder.text = @"Ваше сообщение";
    _placeholder.font = [UIFont systemFontOfSize:15.0];
    _placeholder.textColor = [VKTheme secondaryText];
    _placeholder.backgroundColor = [UIColor clearColor];
    _placeholder.userInteractionEnabled = NO;
    [_inputBar addSubview:_placeholder];

    if ([VKTheme skeuomorphic]) {
        // Надпись в капсуле, а не значок: так выглядела отправка в iOS 6.
        _sendButton = [VKTheme composerSendButton];
    } else {
        _sendButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_sendButton setImage:[VKIcons iconNamed:@"send" size:24.0 color:[VKTheme blue]]
                     forState:UIControlStateNormal];
    }
    [_sendButton addTarget:self action:@selector(sendTapped)
          forControlEvents:UIControlEventTouchUpInside];
    _sendButton.enabled = NO;
    _sendButton.alpha = 0.4;
    [_inputBar addSubview:_sendButton];

    // Полоса «отвечаем на…» появляется над полем ввода и прячется,
    // пока ответ не выбран.
    _replyBar = [[UIView alloc] initWithFrame:CGRectZero];
    _replyBar.backgroundColor = [VKTheme lightBlue];
    _replyBar.hidden = YES;

    UIView *stripe = [[UIView alloc] initWithFrame:CGRectMake(8, 6, 2, 28)];
    stripe.backgroundColor = [VKTheme blue];
    [_replyBar addSubview:stripe];

    _replyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _replyLabel.font = [VKTheme smallFont];
    _replyLabel.textColor = [VKTheme primaryText];
    _replyLabel.backgroundColor = [UIColor clearColor];
    _replyLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_replyBar addSubview:_replyLabel];

    UIButton *cancelReply = [UIButton buttonWithType:UIButtonTypeCustom];
    [cancelReply setImage:[VKIcons iconNamed:@"close" size:16.0 color:[VKTheme secondaryText]]
                 forState:UIControlStateNormal];
    [cancelReply addTarget:self action:@selector(cancelReply)
          forControlEvents:UIControlEventTouchUpInside];
    cancelReply.tag = 77;
    [_replyBar addSubview:cancelReply];

    [self.view addSubview:_replyBar];
    [self.view addSubview:_inputBar];
}

#pragma mark - Меню сообщения

/**
 * Что можно сделать с сообщением.
 *
 * Набор тот же, что в нашем клиенте под Windows Phone и в самом
 * ВКонтакте: ответить, переслать, скопировать, отметить важным, удалить.
 * «Удалить у всех» спрашивается вторым листом — у ВКонтакте на это
 * свои правила (только своё и только сутки), и заранее мы их не знаем:
 * пусть решит сервер, а мы покажем его ответ.
 */
- (void)showMenuForMessage:(VKMessage *)message {
    if (message == nil || message.messageId == 0) return;

    _menuMessage = message;

    _menuSheet = [[UIActionSheet alloc] initWithTitle:nil
                                             delegate:self
                                    cancelButtonTitle:@"Отмена"
                               destructiveButtonTitle:nil
                                    otherButtonTitles:@"Ответить", @"Переслать",
                                                      @"Скопировать текст",
                                                      @"Отметить важным",
                                                      @"Удалить", nil];

    [_menuSheet showInView:self.view];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index == sheet.cancelButtonIndex) return;

    if (sheet == _deleteSheet) {
        [self deleteMenuMessageForEveryone:(index == 0)];
        return;
    }

    if (sheet != _menuSheet) return;

    switch (index) {
        case 0: [self startReply]; break;
        case 1: [self startForward]; break;
        case 2: [self copyMenuMessage]; break;
        case 3: [self markMenuMessageImportant]; break;

        case 4:
            _deleteSheet = [[UIActionSheet alloc] initWithTitle:@"Удалить сообщение?"
                                                       delegate:self
                                              cancelButtonTitle:@"Отмена"
                                         destructiveButtonTitle:@"Удалить у всех"
                                              otherButtonTitles:@"Удалить у себя", nil];
            [_deleteSheet showInView:self.view];
            break;

        default: break;
    }
}

- (void)startReply {
    _replyTo = _menuMessage;

    NSString *preview = _replyTo.text.length > 0 ? _replyTo.text : [_replyTo previewText];
    _replyLabel.text = [NSString stringWithFormat:@"Ответ: %@", preview];

    _replyBar.hidden = NO;
    [self layoutForKeyboard];

    [_input becomeFirstResponder];
}

- (void)cancelReply {
    _replyTo = nil;
    _replyBar.hidden = YES;

    [self layoutForKeyboard];
}

- (void)copyMenuMessage {
    NSString *text = _menuMessage.text.length > 0
        ? _menuMessage.text : [_menuMessage previewText];

    [[UIPasteboard generalPasteboard] setString:text];
}

- (void)markMenuMessageImportant {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%lld", _menuMessage.messageId]
               forKey:@"message_ids"];
    [params setObject:@"1" forKey:@"important"];

    [[VKApi shared] call:@"messages.markAsImportant" params:params
              completion:^(id response, NSError *error) {
        if (error != nil) {
            NSLog(@"[VK2U/чат] «важное» не поставилось: %@", [VKApi describeError:error]);
            [self complain:[VKApi describeError:error]];
        }
    }];
}

- (void)deleteMenuMessageForEveryone:(BOOL)everyone {
    VKMessage *message = _menuMessage;
    if (message == nil) return;

    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%lld", message.messageId]
               forKey:@"message_ids"];
    if (everyone) [params setObject:@"1" forKey:@"delete_for_all"];

    [[VKApi shared] call:@"messages.delete" params:params completion:^(id response, NSError *error) {
        if (error != nil) {
            // Чаще всего это «прошло больше суток» — ответ сервера тут
            // понятнее любой нашей догадки, его и показываем.
            NSLog(@"[VK2U/чат] не удалилось: %@", [VKApi describeError:error]);
            [self complain:[VKApi describeError:error]];
            return;
        }

        [_messages removeObject:message];
        [self rebuildDays];
        [_table reloadData];
    }];
}

/// Переслать: выбираем, куда, тем же списком диалогов.
- (void)startForward {
    VKMessage *message = _menuMessage;

    VKConversationsViewController *picker = [[VKConversationsViewController alloc] init];
    picker.title = @"Переслать";
    picker.showsMenuButton = NO;

    __weak VKChatViewController *weakSelf = self;

    picker.onPick = ^(VKConversation *conversation) {
        [weakSelf forwardMessage:message to:conversation.peerId title:conversation.title];
    };

    UINavigationController *wrapper =
        [[VKNavigationController alloc] initWithRootViewController:picker];
    [VKTheme applyToNavigationBar:wrapper.navigationBar];

    picker.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Отмена"
                                         style:UIBarButtonItemStyleBordered
                                        target:self
                                        action:@selector(dismissPicker)];

    [self presentModalViewController:wrapper animated:YES];
}

- (void)dismissPicker {
    [self dismissModalViewControllerAnimated:YES];
}

- (void)forwardMessage:(VKMessage *)message to:(long long)peerId title:(NSString *)title {
    [self dismissModalViewControllerAnimated:YES];

    long long randomId = ((long long)arc4random() << 16) ^ (long long)arc4random();

    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%lld", peerId] forKey:@"peer_id"];
    [params setObject:[NSString stringWithFormat:@"%lld", message.messageId]
               forKey:@"forward_messages"];
    [params setObject:[NSString stringWithFormat:@"%lld", randomId] forKey:@"random_id"];

    [[VKApi shared] call:@"messages.send" params:params completion:^(id response, NSError *error) {
        if (error != nil) {
            NSLog(@"[VK2U/чат] не переслалось: %@", [VKApi describeError:error]);
            [self complain:[VKApi describeError:error]];
            return;
        }

        NSLog(@"[VK2U/чат] переслано в «%@»", title);
    }];
}

- (void)complain:(NSString *)message {
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:nil
                                                    message:message
                                                   delegate:nil
                                          cancelButtonTitle:@"Понятно"
                                          otherButtonTitles:nil];
    [alert show];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    [self layoutForKeyboard];

    // Кнопки полоса заголовка расставляет сама и не сразу: к первому
    // проходу их ширины ещё нет, а ко второму — уже есть.
    [self layoutTitleView];
}

- (void)layoutForKeyboard {
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    CGFloat top = [VKTheme topInsetForViewController:self];

    CGFloat inputHeight = [self inputBarHeight];
    CGFloat replyHeight = _replyBar.hidden ? 0.0 : VKReplyBarHeight;

    CGFloat barTop = height - _keyboardHeight - inputHeight;

    _inputBar.frame = CGRectMake(0, barTop, width, inputHeight);

    // Полоса ответа живёт прямо над полем ввода и уезжает вместе с ним,
    // когда поднимается клавиатура.
    _replyBar.frame = CGRectMake(0, barTop - replyHeight, width, VKReplyBarHeight);
    _replyLabel.frame = CGRectMake(16, 8, width - 60, 24);
    [_replyBar viewWithTag:77].frame = CGRectMake(width - 40, 6, 32, 28);

    _attachButton.frame = CGRectMake(4, inputHeight - 40, 40, 36);

    // Капсула «Отправить» шире значка: поле уступает ей место. Стоит
    // она у нижнего края поля — как в «Сообщениях», когда текст растёт.
    CGFloat send = [VKTheme skeuomorphic] ? 84.0 : 40.0;

    if ([VKTheme skeuomorphic]) {
        _sendButton.frame = CGRectMake(width - send - 6, inputHeight - 37, send, 30);
    } else {
        _sendButton.frame = CGRectMake(width - 44, inputHeight - 40, 40, 36);
    }

    CGFloat field = width - 48 - send - ([VKTheme skeuomorphic] ? 12.0 : 8.0);

    _input.frame = CGRectMake(48, 7, field, inputHeight - 14);
    _placeholder.frame = CGRectMake(54, 13, field - 14, 20);

    _table.frame = CGRectMake(0, 0, width, barTop - replyHeight);
    _table.contentInset = UIEdgeInsetsMake(top, 0, 0, 0);
    _table.scrollIndicatorInsets = _table.contentInset;

    _spinner.center = CGPointMake(width / 2.0, top + 30);
    _emptyLabel.frame = CGRectMake(20, height / 2.0 - 40, width - 40, 20);
}

- (CGFloat)inputBarHeight {
    if (_input == nil) return VKInputMinHeight;

    // Поле растёт вместе с текстом, но не выше четырёх строк: дальше оно
    // съедает переписку, ради которой всё и открыто.
    CGFloat contentHeight = _input.contentSize.height;
    CGFloat height = MAX(VKInputMinHeight, contentHeight + 14.0);

    return MIN(height, VKInputMaxHeight);
}

#pragma mark - Клавиатура

- (void)keyboardWillChange:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;

    CGRect frame = [[info objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    frame = [self.view convertRect:frame fromView:nil];

    BOOL hiding = [notification.name isEqualToString:UIKeyboardWillHideNotification];

    // Высота берётся из пересечения с нашим видом, а не из самой рамки:
    // на повороте экрана клавиатура приходит в координатах окна, и её
    // «высота» там оказывается шириной.
    _keyboardHeight = hiding ? 0.0 : MAX(0.0, self.view.bounds.size.height - frame.origin.y);

    NSTimeInterval duration = [[info objectForKey:UIKeyboardAnimationDurationUserInfoKey]
                               doubleValue];
    NSInteger curve = [[info objectForKey:UIKeyboardAnimationCurveUserInfoKey] integerValue];

    [UIView beginAnimations:nil context:NULL];
    [UIView setAnimationDuration:duration > 0 ? duration : 0.25];
    [UIView setAnimationCurve:(UIViewAnimationCurve)curve];

    [self layoutForKeyboard];

    [UIView commitAnimations];

    [self scrollToBottomAnimated:NO];
}

#pragma mark - Ввод

- (void)textViewDidChange:(UITextView *)textView {
    _placeholder.hidden = textView.text.length > 0;

    BOOL canSend = [[textView.text stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0;

    _sendButton.enabled = canSend;
    _sendButton.alpha = canSend ? 1.0 : 0.4;

    [UIView animateWithDuration:0.1 animations:^{ [self layoutForKeyboard]; }];
}

- (void)attachTapped {
    // Отправка вложений не сделана: для неё нужен свой загрузчик
    // на multipart, а он в этот заход не поместился. Честная строка лучше
    // кнопки, которая молча ничего не делает.
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:nil
                                                    message:@"Отправка вложений пока не сделана"
                                                   delegate:nil
                                          cancelButtonTitle:@"Понятно"
                                          otherButtonTitles:nil];
    [alert show];
}

- (void)sendTapped {
    NSString *text = [_input.text stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (text.length == 0) return;

    _input.text = @"";
    [self textViewDidChange:_input];

    // Сообщение появляется в списке сразу, не дожидаясь сервера: иначе
    // между нажатием и появлением проходит полсекунды, и человек успевает
    // нажать второй раз.
    VKMessage *pending = [[VKMessage alloc] init];
    pending.text = text;
    pending.outgoing = YES;
    pending.sending = YES;
    pending.date = [[NSDate date] timeIntervalSince1970];
    pending.peerId = _peerId;
    pending.fromId = [VKSession current].userId;

    // Ответ виден и в своём сообщении: без этого отправленное выглядит
    // как обычная реплика, и непонятно, на что оно отвечает.
    if (_replyTo != nil) {
        pending.replyPreview = _replyTo.text.length > 0
            ? _replyTo.text : [_replyTo previewText];
        [self cancelReply];
    }

    [_messages addObject:pending];
    [self rebuildDays];
    [_table reloadData];
    [self scrollToBottomAnimated:YES];

    // random_id отсекает повторы: если ответ потерялся в сети и запрос
    // ушёл дважды, сервер по нему поймёт, что это одно сообщение.
    long long randomId = ((long long)arc4random() << 16) ^ (long long)arc4random();

    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%lld", _peerId] forKey:@"peer_id"];
    [params setObject:text forKey:@"message"];
    [params setObject:[NSString stringWithFormat:@"%lld", randomId] forKey:@"random_id"];
    [params setObject:@"1" forKey:@"dont_parse_links"];

    if (_replyTo.messageId > 0) {
        [params setObject:[NSString stringWithFormat:@"%lld", _replyTo.messageId]
                   forKey:@"reply_to"];
    }

    [[VKApi shared] call:@"messages.send" params:params completion:^(id response, NSError *error) {
        pending.sending = NO;

        if (error != nil) {
            pending.failed = YES;
            NSLog(@"[VK2U/чат] не отправилось: %@", [VKApi describeError:error]);
        } else {
            pending.messageId = [response respondsToSelector:@selector(longLongValue)]
                ? [response longLongValue] : 0;
        }

        [_table reloadData];
    }];
}

#pragma mark - События длинного опроса

/// Сообщение с таким номером в открытой переписке — или nil.
- (VKMessage *)messageWithId:(long long)messageId {
    for (NSUInteger i = 0; i < _messages.count; i++) {
        VKMessage *message = [_messages objectAtIndex:i];
        if (message.messageId == messageId) return message;
    }

    return nil;
}

/// Событие про нашу переписку? События приходят обо всех сразу.
- (BOOL)isOurs:(NSNotification *)note {
    return [[note.userInfo objectForKey:@"peerId"] longLongValue] == _peerId;
}

- (void)messageEdited:(NSNotification *)note {
    if (![self isOurs:note]) return;

    VKMessage *message = [self messageWithId:
                          [[note.userInfo objectForKey:@"messageId"] longLongValue]];
    if (message == nil) return;

    message.text = [note.userInfo objectForKey:@"text"];

    [self rebuildDays];
    [_table reloadData];
}

- (void)messageDeleted:(NSNotification *)note {
    if (![self isOurs:note]) return;

    // Возврат сообщения (сняли отметку «удалено») проще перечитать
    // с сервера: текста и вложений в событии нет.
    if ([[note.userInfo objectForKey:@"restored"] boolValue]) {
        [self loadHistoryOlder:NO];
        return;
    }

    VKMessage *message = [self messageWithId:
                          [[note.userInfo objectForKey:@"messageId"] longLongValue]];
    if (message == nil) return;

    [_messages removeObject:message];
    [self rebuildDays];
    [_table reloadData];
}

- (void)messagesRead:(NSNotification *)note {
    if (![self isOurs:note]) return;

    long long upTo = [[note.userInfo objectForKey:@"messageId"] longLongValue];
    BOOL outgoing = [[note.userInfo objectForKey:@"outgoing"] boolValue];

    BOOL changed = NO;

    for (NSUInteger i = 0; i < _messages.count; i++) {
        VKMessage *message = [_messages objectAtIndex:i];

        if (message.outgoing != outgoing || !message.unread) continue;
        if (message.messageId > upTo) continue;

        message.unread = NO;
        changed = YES;
    }

    if (changed) [_table reloadData];
}

- (void)chatCleared:(NSNotification *)note {
    if (![self isOurs:note]) return;

    [_messages removeAllObjects];
    [self rebuildDays];
    [_table reloadData];
}

#pragma mark - Данные

- (void)loadHistoryOlder:(BOOL)older {
    if (_loading) return;
    if (older && !_hasMore) return;

    _loading = YES;
    if (!older) [_spinner startAnimating];

    NSInteger offset = older ? (NSInteger)_messages.count : 0;

    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%lld", _peerId] forKey:@"peer_id"];
    [params setObject:[NSString stringWithFormat:@"%d", (int)VKChatPageSize] forKey:@"count"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)offset] forKey:@"offset"];
    [params setObject:@"1" forKey:@"extended"];
    // last_seen — не прихоть: без него у собеседника не в сети подпись
    // пуста, потому что сказать «был в сети тогда-то» не из чего.
    // online_mobile и online_app дают «с телефона» и «через Android».
    [params setObject:@"photo_100,online,online_mobile,online_app,last_seen,sex"
               forKey:@"fields"];

    [[VKApi shared] call:@"messages.getHistory"
                  params:params
              completion:^(id response, NSError *error) {
        _loading = NO;
        [_spinner stopAnimating];

        if (![response isKindOfClass:[NSDictionary class]]) {
            if (_messages.count == 0) {
                _emptyLabel.text = [VKApi describeError:error];
                _emptyLabel.hidden = NO;
            }
            return;
        }

        NSMutableDictionary *peers =
            [VKUser peersFromProfiles:VKJsonArray(response, @"profiles")
                               groups:VKJsonArray(response, @"groups")];
        [_peers addEntriesFromDictionary:peers];

        NSArray *items = VKJsonArray(response, @"items");
        NSMutableArray *fresh = [NSMutableArray array];

        // Сервер отдаёт от новых к старым, а показываем мы наоборот.
        for (NSInteger i = (NSInteger)items.count - 1; i >= 0; i--) {
            VKMessage *message = [VKMessage messageFromJson:VKJsonDictionaryAt(items, (NSUInteger)i)
                                                      peers:_peers];
            if (message != nil) [fresh addObject:message];
        }

        _hasMore = (items.count >= (NSUInteger)VKChatPageSize);

        if (older) {
            // Старые уходят наверх — и список должен остаться на месте,
            // а не прыгнуть к началу переписки.
            CGFloat before = _table.contentSize.height;
            CGPoint offsetBefore = _table.contentOffset;

            NSMutableArray *merged = [NSMutableArray arrayWithArray:fresh];
            [merged addObjectsFromArray:_messages];
            _messages = merged;

            [self rebuildDays];
            [_table reloadData];

            CGFloat after = _table.contentSize.height;
            _table.contentOffset = CGPointMake(0, offsetBefore.y + (after - before));
        } else {
            [_messages setArray:fresh];
            [self rebuildDays];
            [_table reloadData];
            [self scrollToBottomAnimated:NO];
        }

        _emptyLabel.hidden = (_messages.count > 0);

        [self updatePresence];
        [self markAsRead];
    }];
}

/// Раскладка по дням. Считается один раз при изменении списка, а не в каждом
/// запросе высоты: сравнение дат для сотни сообщений на прокрутке заметно.
- (void)rebuildDays {
    _days = [NSMutableArray array];
    _dayTitles = [NSMutableArray array];

    NSString *previous = nil;
    NSMutableArray *current = nil;

    for (NSUInteger i = 0; i < _messages.count; i++) {
        VKMessage *message = [_messages objectAtIndex:i];
        NSString *day = VKFormatDayHeader(message.date);

        if (current == nil || ![day isEqualToString:previous]) {
            current = [NSMutableArray array];
            [_days addObject:current];
            [_dayTitles addObject:day != nil ? day : @""];
            previous = day;
        }

        [current addObject:message];
    }
}

- (VKMessage *)messageAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= (NSInteger)_days.count) return nil;

    NSArray *day = [_days objectAtIndex:(NSUInteger)indexPath.section];
    if (indexPath.row >= (NSInteger)day.count) return nil;

    return [day objectAtIndex:(NSUInteger)indexPath.row];
}

- (void)updatePresence {
    UILabel *presence = (UILabel *)[self.navigationItem.titleView viewWithTag:12];
    if (presence == nil) return;

    if (_isGroupChat) {
        presence.text = @"беседа";
        return;
    }

    VKUser *peer = [_peers objectForKey:[NSNumber numberWithLongLong:_peerId]];
    presence.text = peer != nil ? [peer presenceDescription] : @"";

    // Надпись появилась или пропала — связка «аватарка + имя» должна
    // встать заново, иначе имя останется висеть на месте двух строк.
    [self layoutTitleView];
}

- (void)markAsRead {
    if (![VKSettings markAsRead]) return;

    NSDictionary *params = [NSDictionary dictionaryWithObject:
                            [NSString stringWithFormat:@"%lld", _peerId] forKey:@"peer_id"];

    [[VKApi shared] call:@"messages.markAsRead" params:params completion:nil];
}

- (void)messageArrived:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;
    long long peerId = [[info objectForKey:@"peerId"] longLongValue];

    if (peerId != _peerId) return;

    // Своё же сообщение, вернувшееся от сервера: оно уже в списке, добавлять
    // второй раз нельзя.
    BOOL outgoing = [[info objectForKey:@"outgoing"] boolValue];
    long long messageId = [[info objectForKey:@"messageId"] longLongValue];

    for (NSUInteger i = 0; i < _messages.count; i++) {
        VKMessage *known = [_messages objectAtIndex:i];
        if (known.messageId == messageId && messageId != 0) return;
    }

    VKMessage *message = [[VKMessage alloc] init];
    message.messageId = messageId;
    message.peerId = peerId;
    message.fromId = [[info objectForKey:@"fromId"] longLongValue];
    message.date = [[info objectForKey:@"date"] doubleValue];
    message.text = [info objectForKey:@"text"];
    message.outgoing = outgoing;

    [_messages addObject:message];
    [self rebuildDays];
    [_table reloadData];
    [self scrollToBottomAnimated:YES];

    _emptyLabel.hidden = YES;

    [self markAsRead];

    // В событии LongPoll вложений нет — только текст. Если сообщение
    // пришло с картинкой, текст будет пустым, и его надо дочитать.
    if (message.text.length == 0 && messageId != 0) [self refetchMessage:messageId];
}

- (void)refetchMessage:(long long)messageId {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%lld", messageId] forKey:@"message_ids"];
    [params setObject:@"1" forKey:@"extended"];

    [[VKApi shared] call:@"messages.getById" params:params completion:^(id response, NSError *error) {
        NSArray *items = VKJsonArray(response, @"items");
        NSDictionary *json = VKJsonDictionaryAt(items, 0);
        if (json == nil) return;

        VKMessage *full = [VKMessage messageFromJson:json peers:_peers];
        if (full == nil) return;

        for (NSUInteger i = 0; i < _messages.count; i++) {
            VKMessage *known = [_messages objectAtIndex:i];
            if (known.messageId != messageId) continue;

            [_messages replaceObjectAtIndex:i withObject:full];
            [_table reloadData];
            return;
        }
    }];
}

- (void)scrollToBottomAnimated:(BOOL)animated {
    if (_days.count == 0) return;

    NSInteger section = (NSInteger)_days.count - 1;
    NSArray *lastDay = [_days objectAtIndex:(NSUInteger)section];
    if (lastDay.count == 0) return;

    NSIndexPath *last = [NSIndexPath indexPathForRow:(NSInteger)lastDay.count - 1
                                           inSection:section];
    [_table scrollToRowAtIndexPath:last
                  atScrollPosition:UITableViewScrollPositionBottom
                          animated:animated];
}

#pragma mark - Таблица

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)_days.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[[_days objectAtIndex:(NSUInteger)section] count];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    VKMessage *message = [self messageAtIndexPath:indexPath];
    if (message == nil) return 0.0;

    return [VKMessageCell heightForMessage:message width:tableView.bounds.size.width];
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return 30.0;
}

/// Плашка с днём: серый овал по центру, как в переписке ВКонтакте.
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    UIView *holder = [[UIView alloc] initWithFrame:
                      CGRectMake(0, 0, tableView.bounds.size.width, 30)];
    holder.backgroundColor = [UIColor clearColor];

    NSString *title = [_dayTitles objectAtIndex:(NSUInteger)section];
    CGSize size = [title sizeWithFont:[VKTheme smallFont]];

    UILabel *pill = [[UILabel alloc] initWithFrame:
                     CGRectMake((tableView.bounds.size.width - size.width - 20) / 2.0, 4,
                                size.width + 20, 22)];
    pill.text = title;
    pill.font = [VKTheme smallFont];
    pill.textColor = [UIColor whiteColor];
    pill.textAlignment = NSTextAlignmentCenter;
    pill.backgroundColor = [UIColor colorWithWhite:0.45 alpha:0.45];
    pill.layer.cornerRadius = 11.0;
    pill.clipsToBounds = YES;
    [holder addSubview:pill];

    return holder;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"message";

    VKMessageCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[VKMessageCell alloc] initWithStyle:UITableViewCellStyleDefault
                                    reuseIdentifier:identifier];
    }

    VKMessage *message = [self messageAtIndexPath:indexPath];

    VKUser *sender = [_peers objectForKey:[NSNumber numberWithLongLong:message.fromId]];
    BOOL showSender = _isGroupChat && !message.outgoing;

    [cell fillWithMessage:message
               senderName:[sender displayName]
              senderPhoto:sender.photo
               showSender:showSender];

    cell.onAttachmentTap = ^(NSInteger index) {
        [self openAttachment:index ofMessage:message];
    };

    cell.onLongPress = ^{
        [self showMenuForMessage:message];
    };

    return cell;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    // Долистали до начала — подтягиваем предыдущие сорок.
    if (scrollView.contentOffset.y < -scrollView.contentInset.top + 40.0 && _hasMore && !_loading) {
        [self loadHistoryOlder:YES];
    }
}

#pragma mark - Вложения

- (void)openAttachment:(NSInteger)index ofMessage:(VKMessage *)message {
    if (index < 0 || index >= (NSInteger)message.attachments.count) return;

    VKAttachment *attachment = [message.attachments objectAtIndex:(NSUInteger)index];

    // Что делать с вложением, решает одно место на всё приложение:
    // у ленты, страницы и переписки правила одни и те же.
    [VKAttachmentOpener open:attachment neighbours:message.attachments from:self];
}

#pragma mark - Прочее

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    return orientation != UIInterfaceOrientationPortraitUpsideDown;
}

- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)orientation {
    [_table reloadData];
}

@end
