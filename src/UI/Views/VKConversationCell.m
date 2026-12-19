//
//  VKConversationCell.m
//

#import "VKConversationCell.h"
#import "VKConversation.h"
#import "VKMessage.h"
#import "VKUser.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKImageLoader.h"

static const CGFloat VKConversationCellHeight = 74.0;
static const CGFloat VKConversationAvatar = 50.0;

@implementation VKConversationCell {
    UIImageView *_avatar;
    UILabel *_title;
    UILabel *_time;
    UILabel *_preview;
    UILabel *_badge;
    UIImageView *_badgeShell;     // капсула под счётчиком в духе iOS 6
    UIView *_onlineDot;
    UIImageView *_muted;
    UIImageView *_senderAvatar;
}

+ (CGFloat)height { return VKConversationCellHeight; }

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self == nil) return nil;

    CGFloat padding = [VKTheme cellPadding];

    _avatar = [[UIImageView alloc] initWithFrame:
               CGRectMake(padding, 12, VKConversationAvatar, VKConversationAvatar)];
    _avatar.contentMode = UIViewContentModeScaleAspectFill;
    _avatar.clipsToBounds = YES;
    _avatar.layer.cornerRadius = VKConversationAvatar / 2.0;
    [self.contentView addSubview:_avatar];

    // Синяя точка «в сети» — в правом нижнем углу аватарки, с белой
    // обводкой: без неё точка теряется на тёмной фотографии.
    _onlineDot = [[UIView alloc] initWithFrame:
                  CGRectMake(padding + VKConversationAvatar - 14,
                             12 + VKConversationAvatar - 14, 14, 14)];
    _onlineDot.backgroundColor = [VKTheme blue];
    _onlineDot.layer.cornerRadius = 7.0;
    _onlineDot.layer.borderWidth = 2.0;
    _onlineDot.layer.borderColor = [UIColor whiteColor].CGColor;
    _onlineDot.hidden = YES;
    [self.contentView addSubview:_onlineDot];

    _title = [[UILabel alloc] initWithFrame:CGRectZero];
    _title.backgroundColor = [UIColor clearColor];
    _title.font = [UIFont systemFontOfSize:17.0];
    _title.textColor = [VKTheme primaryText];
    [self.contentView addSubview:_title];

    _time = [[UILabel alloc] initWithFrame:CGRectZero];
    _time.backgroundColor = [UIColor clearColor];
    _time.font = [VKTheme smallFont];
    _time.textColor = [VKTheme secondaryText];
    _time.textAlignment = NSTextAlignmentRight;
    [self.contentView addSubview:_time];

    _preview = [[UILabel alloc] initWithFrame:CGRectZero];
    _preview.backgroundColor = [UIColor clearColor];
    _preview.font = [UIFont systemFontOfSize:14.0];
    _preview.textColor = [VKTheme secondaryText];
    _preview.numberOfLines = 2;
    [self.contentView addSubview:_preview];

    _senderAvatar = [[UIImageView alloc] initWithFrame:CGRectZero];
    _senderAvatar.contentMode = UIViewContentModeScaleAspectFill;
    _senderAvatar.clipsToBounds = YES;
    _senderAvatar.layer.cornerRadius = 9.0;
    _senderAvatar.hidden = YES;
    [self.contentView addSubview:_senderAvatar];

    // Подложка счётчика в духе iOS 6 — выпуклая капсула под надписью.
    _badgeShell = [[UIImageView alloc] initWithFrame:CGRectZero];
    _badgeShell.hidden = YES;
    [self.contentView addSubview:_badgeShell];

    _badge = [[UILabel alloc] initWithFrame:CGRectZero];
    _badge.font = [UIFont boldSystemFontOfSize:12.0];
    _badge.textColor = [UIColor whiteColor];
    _badge.backgroundColor = [VKTheme blue];
    _badge.textAlignment = NSTextAlignmentCenter;
    _badge.layer.cornerRadius = 10.0;
    _badge.clipsToBounds = YES;
    _badge.hidden = YES;
    [self.contentView addSubview:_badge];

    _muted = [[UIImageView alloc] initWithFrame:CGRectZero];
    _muted.hidden = YES;
    [self.contentView addSubview:_muted];

    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat padding = [VKTheme cellPadding];
    CGFloat left = padding * 2 + VKConversationAvatar;
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat right = width - padding;

    _time.frame = CGRectMake(right - 70, 14, 70, 14);

    CGFloat titleRight = right - 78;
    _title.frame = CGRectMake(left, 12, titleRight - left, 20);

    // Значок отключённых уведомлений идёт сразу за именем, а не в углу:
    // так он читается как часть названия беседы, чем и является.
    if (!_muted.hidden) {
        CGSize titleSize = [_title.text sizeWithFont:_title.font];
        CGFloat iconLeft = MIN(left + titleSize.width + 6, titleRight - 18);
        _muted.frame = CGRectMake(iconLeft, 16, 14, 14);
    }

    CGFloat previewLeft = left;

    if (!_senderAvatar.hidden) {
        _senderAvatar.frame = CGRectMake(left, 38, 18, 18);
        previewLeft += 24;
    }

    _preview.frame = CGRectMake(previewLeft, 34, right - previewLeft - 30, 34);

    if (!_badge.hidden) {
        CGSize badgeSize = [_badge.text sizeWithFont:_badge.font];
        CGFloat badgeWidth = MAX(20.0, badgeSize.width + 12.0);
        _badge.frame = CGRectMake(right - badgeWidth, 40, badgeWidth, 20);
        _badgeShell.frame = _badge.frame;
    }
}

- (void)fillWithConversation:(VKConversation *)conversation {
    _title.text = conversation.title;
    _time.text = [conversation dateText];

    VKMessage *last = conversation.lastMessage;
    NSString *preview = [last previewText];

    // В беседе перед текстом — имя написавшего, иначе непонятно, кто говорит.
    if (conversation.isGroupChat && conversation.lastSender != nil && last.serviceText == nil) {
        NSString *name = conversation.lastSender.firstName;
        if (name.length == 0) name = [conversation.lastSender displayName];
        preview = [NSString stringWithFormat:@"%@: %@", name, preview];
    }

    _preview.text = preview;

    // Своё непрочитанное сообщение подсвечивать незачем — непрочитано оно
    // у собеседника, а не у нас.
    BOOL unread = conversation.unreadCount > 0;

    UIColor *background = unread
        ? [UIColor colorWithRed:0.937 green:0.953 blue:0.973 alpha:1.0]
        : [UIColor whiteColor];

    // Красится и ячейка, и её содержимое.
    //
    // Только содержимое — нельзя: на iPad оно уже самой ячейки, и подсветка
    // непрочитанного превращается в белую рамку вокруг цветного
    // прямоугольника. Ровно это и было видно на первом живом запуске.
    //
    // В духе iOS 6 вместо цвета — подложка картинкой: градиент и вырезанный
    // разделитель. Цвета тогда прозрачные, иначе они легли бы поверх неё.
    BOOL skeuomorphic = [VKTheme skeuomorphic];

    if (skeuomorphic) {
        self.backgroundView = [[UIImageView alloc] initWithImage:
                               [VKTheme listRowHighlighted:unread
                                                    height:[VKConversationCell height]]];
        background = [UIColor clearColor];
    } else {
        self.backgroundView = nil;
    }

    self.backgroundColor = background;
    self.contentView.backgroundColor = background;

    if (unread) {
        _badge.hidden = NO;
        _badge.text = [NSString stringWithFormat:@"%ld", (long)conversation.unreadCount];

        // У беседы с отключённым звуком плашка серая: цифра там означает
        // «пришло», а не «требует внимания».
        UIColor *tone = conversation.muted
            ? [UIColor colorWithWhite:0.66 alpha:1.0] : [VKTheme blue];

        if (skeuomorphic) {
            _badge.backgroundColor = [UIColor clearColor];
            _badge.layer.cornerRadius = 0.0;
            _badgeShell.image = [VKTheme badgeCapsuleWithColor:tone];
            _badgeShell.hidden = NO;
            [VKTheme embossLabel:_badge onDark:YES];
        } else {
            _badge.backgroundColor = tone;
            _badgeShell.hidden = YES;
        }
    } else {
        _badge.hidden = YES;
        _badgeShell.hidden = YES;
    }

    _muted.hidden = !conversation.muted;
    if (conversation.muted) {
        _muted.image = [VKIcons iconNamed:@"dot" size:8.0 color:[VKTheme secondaryText]];
    }

    _onlineDot.hidden = !(conversation.peer != nil && conversation.peer.online);

    UIImage *placeholder = conversation.isGroupChat || conversation.peer.isCommunity
        ? [VKTheme communityPlaceholder] : [VKTheme avatarPlaceholder];

    [VKImageLoader loadURL:conversation.photo intoImage:_avatar placeholder:placeholder];

    if (conversation.isGroupChat && conversation.lastSender.photo.length > 0) {
        _senderAvatar.hidden = NO;
        [VKImageLoader loadURL:conversation.lastSender.photo
                     intoImage:_senderAvatar
                   placeholder:[VKTheme avatarPlaceholder]];
    } else {
        _senderAvatar.hidden = YES;
    }

    [self setNeedsLayout];
}

@end
