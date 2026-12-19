//
//  VKUserCell.m
//

#import "VKUserCell.h"
#import "VKUser.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKImageLoader.h"

static const CGFloat VKUserCellHeight = 64.0;
static const CGFloat VKUserAvatar = 44.0;

@implementation VKUserCell {
    UIImageView *_avatar;
    UILabel *_name;
    UILabel *_detail;
    UIImageView *_presence;
}

+ (CGFloat)height { return VKUserCellHeight; }

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self == nil) return nil;

    CGFloat padding = [VKTheme cellPadding];

    _avatar = [[UIImageView alloc] initWithFrame:
               CGRectMake(padding, 10, VKUserAvatar, VKUserAvatar)];
    _avatar.contentMode = UIViewContentModeScaleAspectFill;
    _avatar.clipsToBounds = YES;
    _avatar.layer.cornerRadius = VKUserAvatar / 2.0;
    [self.contentView addSubview:_avatar];

    _name = [[UILabel alloc] initWithFrame:CGRectZero];
    _name.backgroundColor = [UIColor clearColor];
    _name.font = [UIFont systemFontOfSize:16.0];
    _name.textColor = [VKTheme primaryText];
    [self.contentView addSubview:_name];

    _detail = [[UILabel alloc] initWithFrame:CGRectZero];
    _detail.backgroundColor = [UIColor clearColor];
    _detail.font = [VKTheme subtitleFont];
    _detail.textColor = [VKTheme secondaryText];
    [self.contentView addSubview:_detail];

    _presence = [[UIImageView alloc] initWithFrame:CGRectZero];
    _presence.hidden = YES;
    [self.contentView addSubview:_presence];

    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat padding = [VKTheme cellPadding];
    CGFloat left = padding * 2 + VKUserAvatar;
    CGFloat right = self.contentView.bounds.size.width - padding;
    CGFloat available = right - left - (_presence.hidden ? 0 : 28);

    if (_detail.text.length > 0) {
        _name.frame = CGRectMake(left, 13, available, 20);
        _detail.frame = CGRectMake(left, 34, available, 18);
    } else {
        _name.frame = CGRectMake(left, 22, available, 20);
        _detail.frame = CGRectZero;
    }

    _presence.frame = CGRectMake(right - 20, (VKUserCellHeight - 20) / 2.0, 20, 20);
}

- (void)fillWithUser:(VKUser *)user detail:(NSString *)detail {
    _name.text = [user displayName];
    _detail.text = detail;

    UIImage *placeholder = user.isCommunity
        ? [VKTheme communityPlaceholder] : [VKTheme avatarPlaceholder];

    [VKImageLoader loadURL:user.photo intoImage:_avatar placeholder:placeholder];

    [self setNeedsLayout];
}

- (void)setPresenceIcon:(NSString *)iconName {
    if (iconName.length == 0) {
        _presence.hidden = YES;
        _presence.image = nil;
    } else {
        _presence.hidden = NO;
        // Размер разный: точка «в сети» мельче значка платформы, иначе
        // она выглядит кляксой.
        CGFloat size = [iconName isEqualToString:@"dot"] ? 10.0 : 18.0;
        _presence.image = [VKIcons iconNamed:iconName size:size color:[VKTheme blue]];
    }

    [self setNeedsLayout];
}

@end
