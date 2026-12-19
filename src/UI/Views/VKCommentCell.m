//
//  VKCommentCell.m
//

#import "VKCommentCell.h"
#import "VKComment.h"
#import "VKAttachment.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKFormat.h"
#import "VKImageLoader.h"

static const CGFloat VKCommentAvatar = 36.0;
static const CGFloat VKCommentPadding = 12.0;
static const CGFloat VKCommentRowHeight = 26.0;      // строка вложения
static const CGFloat VKCommentPictureHeight = 140.0; // картинка во вложении

@implementation VKCommentCell {
    UIImageView *_avatar;
    UILabel *_name;
    UILabel *_date;
    UILabel *_text;
    UILabel *_likes;
    UIImageView *_heart;

    /// Виды вложений пересобираются на каждое заполнение: их число
    /// у соседних комментариев разное, и прятать лишние сложнее,
    /// чем выбросить.
    NSMutableArray *_attachmentViews;

    VKComment *_comment;
}

@synthesize onAttachment = _onAttachment;

#pragma mark - Размеры

/// Ответ в ветке сдвинут вправо на ширину аватарки корня и с аватаркой
/// поменьше — так ветка читается как ветка, как во ВКонтакте.
+ (CGFloat)indentFor:(VKComment *)comment {
    return comment.depth > 0 ? VKCommentAvatar + 10.0 : 0.0;
}

+ (CGFloat)avatarFor:(VKComment *)comment {
    return comment.depth > 0 ? 28.0 : VKCommentAvatar;
}

+ (CGFloat)textWidthFor:(VKComment *)comment width:(CGFloat)width {
    return width - VKCommentPadding * 2 - [self indentFor:comment]
         - [self avatarFor:comment] - 10.0;
}

+ (CGFloat)textHeightFor:(VKComment *)comment width:(CGFloat)width {
    if (comment.text.length == 0) return 0.0;

    CGSize size = [comment.text sizeWithFont:[UIFont systemFontOfSize:14.0]
                           constrainedToSize:CGSizeMake([self textWidthFor:comment width:width], 10000)
                               lineBreakMode:NSLineBreakByWordWrapping];

    return ceilf(size.height);
}

+ (CGFloat)attachmentsHeightFor:(VKComment *)comment {
    CGFloat height = 0.0;

    for (NSUInteger i = 0; i < comment.attachments.count; i++) {
        VKAttachment *attachment = [comment.attachments objectAtIndex:i];
        height += [attachment showsAsPicture] ? VKCommentPictureHeight : VKCommentRowHeight;
        height += 6.0;
    }

    return height;
}

+ (CGFloat)heightForComment:(VKComment *)comment width:(CGFloat)width {
    // Имя с датой, текст, вложения, отметки — и всё это не ниже аватарки:
    // короткий комментарий без аватарки выглядел бы обрезанным.
    CGFloat height = 10.0 + 18.0;

    CGFloat text = [self textHeightFor:comment width:width];
    if (text > 0) height += text + 4.0;

    height += [self attachmentsHeightFor:comment];

    if (comment.likesCount > 0) height += 20.0;

    height += 10.0;

    return MAX(height, [self avatarFor:comment] + 20.0);
}

#pragma mark - Сборка

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self == nil) return nil;

    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.contentView.backgroundColor = [VKTheme listBackground];

    _attachmentViews = [NSMutableArray array];

    _avatar = [[UIImageView alloc] initWithFrame:CGRectZero];
    _avatar.contentMode = UIViewContentModeScaleAspectFill;
    _avatar.clipsToBounds = YES;
    _avatar.layer.cornerRadius = VKCommentAvatar / 2.0;
    [self.contentView addSubview:_avatar];

    _name = [[UILabel alloc] initWithFrame:CGRectZero];
    _name.backgroundColor = [UIColor clearColor];
    _name.font = [UIFont boldSystemFontOfSize:13.0];
    _name.textColor = [VKTheme blue];
    [self.contentView addSubview:_name];

    _date = [[UILabel alloc] initWithFrame:CGRectZero];
    _date.backgroundColor = [UIColor clearColor];
    _date.font = [UIFont systemFontOfSize:11.0];
    _date.textColor = [VKTheme secondaryText];
    _date.textAlignment = NSTextAlignmentRight;
    [self.contentView addSubview:_date];

    _text = [[UILabel alloc] initWithFrame:CGRectZero];
    _text.backgroundColor = [UIColor clearColor];
    _text.font = [UIFont systemFontOfSize:14.0];
    _text.textColor = [VKTheme primaryText];
    _text.numberOfLines = 0;
    [self.contentView addSubview:_text];

    _heart = [[UIImageView alloc] initWithFrame:CGRectZero];
    [self.contentView addSubview:_heart];

    _likes = [[UILabel alloc] initWithFrame:CGRectZero];
    _likes.backgroundColor = [UIColor clearColor];
    _likes.font = [UIFont systemFontOfSize:11.0];
    _likes.textColor = [VKTheme secondaryText];
    [self.contentView addSubview:_likes];

    return self;
}

#pragma mark - Заполнение

- (void)fillWithComment:(VKComment *)comment {
    _comment = comment;

    NSString *name = comment.authorName;
    if (comment.replyToName.length > 0) {
        name = [NSString stringWithFormat:@"%@ ответил %@", name, comment.replyToName];
    }

    _name.text = name;
    _date.text = comment.deleted ? @"" : VKFormatAgo(comment.date);
    _text.text = comment.text;

    // Удалённый, оставленный ради ветки, — серым: это место, а не слова.
    _text.textColor = comment.deleted ? [VKTheme secondaryText] : [VKTheme primaryText];

    _avatar.image = [VKTheme avatarPlaceholder];
    [VKImageLoader loadURL:comment.authorPhoto
                 intoImage:_avatar
               placeholder:[VKTheme avatarPlaceholder]];

    BOOL liked = comment.likesCount > 0;
    _heart.hidden = !liked;
    _likes.hidden = !liked;

    if (liked) {
        _heart.image = [VKIcons iconNamed:@"like" size:13.0
                                    color:(comment.userLikes
                                           ? [UIColor colorWithRed:0.9 green:0.25 blue:0.25 alpha:1.0]
                                           : [VKTheme secondaryText])];
        _likes.text = VKFormatCount(comment.likesCount);
    }

    [self rebuildAttachments];
    [self setNeedsLayout];
}

- (void)rebuildAttachments {
    for (NSUInteger i = 0; i < _attachmentViews.count; i++) {
        [[_attachmentViews objectAtIndex:i] removeFromSuperview];
    }
    [_attachmentViews removeAllObjects];

    for (NSUInteger i = 0; i < _comment.attachments.count; i++) {
        VKAttachment *attachment = [_comment.attachments objectAtIndex:i];

        UIView *view = [attachment showsAsPicture]
            ? [self pictureViewFor:attachment]
            : [self rowViewFor:attachment];

        view.tag = (NSInteger)i;

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
                                       initWithTarget:self action:@selector(attachmentTapped:)];
        view.userInteractionEnabled = YES;
        [view addGestureRecognizer:tap];

        [self.contentView addSubview:view];
        [_attachmentViews addObject:view];
    }
}

- (UIView *)pictureViewFor:(VKAttachment *)attachment {
    UIImageView *picture = [[UIImageView alloc] initWithFrame:CGRectZero];
    picture.contentMode = UIViewContentModeScaleAspectFill;
    picture.clipsToBounds = YES;
    picture.backgroundColor = [VKTheme pageBackground];

    [VKImageLoader loadURL:attachment.previewURL intoImage:picture placeholder:nil];

    return picture;
}

- (UIView *)rowViewFor:(VKAttachment *)attachment {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    row.backgroundColor = [UIColor clearColor];

    UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 4, 18, 18)];
    icon.image = [VKIcons iconNamed:[attachment iconName] size:18.0 color:[VKTheme blue]];
    [row addSubview:icon];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont systemFontOfSize:13.0];
    label.textColor = [VKTheme linkText];
    label.text = attachment.title.length > 0 ? attachment.title : [attachment summary];
    label.tag = 1;
    [row addSubview:label];

    return row;
}

- (void)attachmentTapped:(UITapGestureRecognizer *)tap {
    if (_onAttachment != nil) _onAttachment(tap.view.tag);
}

#pragma mark - Раскладка

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.contentView.bounds.size.width;
    CGFloat indent = [[self class] indentFor:_comment];
    CGFloat avatar = [[self class] avatarFor:_comment];
    CGFloat left = VKCommentPadding + indent + avatar + 10.0;
    CGFloat inner = [[self class] textWidthFor:_comment width:width];

    _avatar.frame = CGRectMake(VKCommentPadding + indent, 10, avatar, avatar);
    _avatar.layer.cornerRadius = avatar / 2.0;

    CGFloat y = 10.0;

    _name.frame = CGRectMake(left, y, inner - 70.0, 18.0);
    _date.frame = CGRectMake(width - VKCommentPadding - 68.0, y, 68.0, 18.0);
    y += 18.0;

    CGFloat text = [[self class] textHeightFor:_comment width:width];
    if (text > 0) {
        _text.frame = CGRectMake(left, y + 2.0, inner, text);
        y += text + 4.0;
    } else {
        _text.frame = CGRectZero;
    }

    for (NSUInteger i = 0; i < _attachmentViews.count; i++) {
        UIView *view = [_attachmentViews objectAtIndex:i];
        VKAttachment *attachment = [_comment.attachments objectAtIndex:i];

        if ([attachment showsAsPicture]) {
            view.frame = CGRectMake(left, y, MIN(inner, 200.0), VKCommentPictureHeight);
            y += VKCommentPictureHeight + 6.0;
        } else {
            view.frame = CGRectMake(left, y, inner, VKCommentRowHeight);

            UILabel *label = (UILabel *)[view viewWithTag:1];
            label.frame = CGRectMake(24.0, 0, inner - 24.0, VKCommentRowHeight);

            y += VKCommentRowHeight + 6.0;
        }
    }

    if (!_heart.hidden) {
        _heart.frame = CGRectMake(left, y + 2.0, 13.0, 13.0);
        _likes.frame = CGRectMake(left + 17.0, y, 60.0, 16.0);
    }
}

@end
