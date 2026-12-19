//
//  VKTrackCell.m
//

#import "VKTrackCell.h"
#import "VKAttachment.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKCovers.h"
#import "VKFormat.h"
#import "VKMediaCache.h"

static const CGFloat VKTrackCellHeight = 58.0;
static const CGFloat VKTrackCover = 44.0;

@implementation VKTrackCell {
    UIImageView *_cover;
    UIView *_shade;          // затемнение под значком у звучащей записи
    UIImageView *_state;
    UILabel *_title;
    UILabel *_artist;
    UILabel *_duration;
    UIImageView *_saved;      // отметка «лежит на устройстве»
}

+ (CGFloat)height { return VKTrackCellHeight; }

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self == nil) return nil;

    _cover = [[UIImageView alloc] initWithFrame:CGRectZero];
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.clipsToBounds = YES;
    _cover.backgroundColor = [VKTheme placeholderBackground];
    [self.contentView addSubview:_cover];

    // Значок проигрывания лежит поверх обложки, а не вместо неё: иначе
    // у звучащей записи картинка пропадает — ровно у той, на которую
    // смотрят.
    _shade = [[UIView alloc] initWithFrame:CGRectZero];
    _shade.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    _shade.hidden = YES;
    [self.contentView addSubview:_shade];

    _state = [[UIImageView alloc] initWithFrame:CGRectZero];
    _state.contentMode = UIViewContentModeCenter;
    _state.hidden = YES;
    [self.contentView addSubview:_state];

    _title = [[UILabel alloc] initWithFrame:CGRectZero];
    _title.backgroundColor = [UIColor clearColor];
    _title.font = [UIFont systemFontOfSize:15.0];
    _title.textColor = [VKTheme primaryText];
    [self.contentView addSubview:_title];

    _artist = [[UILabel alloc] initWithFrame:CGRectZero];
    _artist.backgroundColor = [UIColor clearColor];
    _artist.font = [VKTheme subtitleFont];
    _artist.textColor = [VKTheme secondaryText];
    [self.contentView addSubview:_artist];

    // Отметка о скачанном стоит рядом с длительностью и ровно тем же
    // значком, каким скачивают: одно действие — один образ.
    _saved = [[UIImageView alloc] initWithFrame:CGRectZero];
    _saved.contentMode = UIViewContentModeCenter;
    _saved.hidden = YES;
    [self.contentView addSubview:_saved];

    _duration = [[UILabel alloc] initWithFrame:CGRectZero];
    _duration.backgroundColor = [UIColor clearColor];
    _duration.font = [VKTheme smallFont];
    _duration.textColor = [VKTheme secondaryText];
    _duration.textAlignment = NSTextAlignmentRight;
    [self.contentView addSubview:_duration];

    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.contentView.bounds.size.width;
    CGFloat top = (VKTrackCellHeight - VKTrackCover) / 2.0;

    CGRect square = CGRectMake(12, top, VKTrackCover, VKTrackCover);

    _cover.frame = square;
    _shade.frame = square;
    _state.frame = square;

    CGFloat left = 12 + VKTrackCover + 12;
    CGFloat right = 52;

    _duration.frame = CGRectMake(width - right + 4, 20, right - 16, 16);
    _saved.frame = CGRectMake(width - right + 4, 34, right - 16, 16);

    // Когда снизу стоит отметка, время поднимается: иначе они налезают
    // друг на друга.
    if (!_saved.hidden) _duration.frame = CGRectMake(width - right + 4, 12, right - 16, 16);

    _title.frame = CGRectMake(left, 11, width - left - right, 19);
    _artist.frame = CGRectMake(left, 30, width - left - right, 17);
}

- (void)fillWithTrack:(VKAttachment *)track playing:(BOOL)playing paused:(BOOL)paused {
    _title.text = track.title;
    _artist.text = track.subtitle;
    _duration.text = VKFormatDuration(track.duration);

    /*
     * Недоступная запись — приглушённая.
     *
     * Убрать её из списка нельзя: она есть и у самого ВКонтакте, человек
     * её там видел и будет искать. Но и делать вид, что она заиграет,
     * незачем — отсюда половинная яркость: видно, что запись есть,
     * и видно, что с ней что-то не так. Объяснение — при нажатии
     * (см. VKAudioViewController).
     */
    CGFloat alpha = track.restricted ? 0.4 : 1.0;

    _title.alpha = alpha;
    _artist.alpha = alpha;
    _duration.alpha = alpha;
    _cover.alpha = alpha;

    BOOL saved = [VKMediaCache hasKind:VKMediaKindAudio attachment:track];

    _saved.hidden = !saved;

    if (saved) {
        _saved.image = [VKIcons iconNamed:@"download" size:14.0
                                    color:[VKTheme secondaryText]];
    }

    // Раскладка зависит от отметки, а её меняем только что — значит,
    // пересчитать надо заново.
    [self setNeedsLayout];

    BOOL current = (playing || paused);

    _shade.hidden = !current;
    _state.hidden = !current;

    if (current) {
        _state.image = [VKIcons iconNamed:(playing ? @"pause" : @"play")
                                     size:22.0
                                    color:[UIColor whiteColor]];
    }

    [VKCovers loadCoverForTrack:track
                      intoImage:_cover
                    placeholder:[VKTheme trackPlaceholderWithSide:VKTrackCover]];
}

@end
