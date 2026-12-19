//
//  VKAudioPlayer.m
//

#import "VKAudioPlayer.h"
#import "VKAttachment.h"
#import "VKHttp.h"
#import "VKHls.h"
#import "VKCovers.h"
#import "VKStreamServer.h"
#import "VKMediaCache.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKAuth.h"
#import "VKImageLoader.h"

#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>

NSString *const VKAudioPlayerChangedNotification = @"VKAudioPlayerChanged";

/// Как часто полоса прокрутки узнаёт новое время. Четыре раза в секунду —
/// глазу довольно, а на iPhone 4 это ещё и не греет процессор.
static const NSTimeInterval VKAudioTick = 0.25;

/// Отметка для наблюдения за состоянием записи: адрес переменной, ничего
/// больше — так принято в KVO, чтобы не перепутать свои уведомления
/// с чужими.
static void *VKAudioItemStatus = &VKAudioItemStatus;

@implementation VKAudioPlayer {
    AVPlayer *_player;
    AVPlayerItem *_item;

    NSArray *_queue;
    NSTimer *_ticker;
    BOOL _opening;
}

@synthesize current = _current;
@synthesize shuffle = _shuffle;
@synthesize repeatMode = _repeatMode;

+ (VKAudioPlayer *)shared {
    static VKAudioPlayer *player = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ player = [[VKAudioPlayer alloc] init]; });
    return player;
}

- (id)init {
    self = [super init];
    if (self) {
        // Без явного режима звук не идёт при выключенном звонке — телефон
        // считает, что это системный сигнал, и молчит. С Playback же он
        // играет и при запертом экране: остальное делает ключ
        // UIBackgroundModes в Info.plist.
        AVAudioSession *session = [AVAudioSession sharedInstance];
        [session setCategory:AVAudioSessionCategoryPlayback error:NULL];
        [session setActive:YES error:NULL];

        // Кнопки на гарнитуре и в системной шторке приходят событиями
        // удалённого управления, и просить их надо самому.
        [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
    }
    return self;
}

#pragma mark - Состояние

- (BOOL)playing {
    return _player != nil && _player.rate > 0.01;
}

- (BOOL)loading {
    if (_opening) return YES;
    return _item != nil && _item.status == AVPlayerItemStatusUnknown;
}

- (NSTimeInterval)position {
    if (_item == nil) return 0.0;

    CMTime now = [_item currentTime];
    if (CMTIME_IS_INVALID(now) || CMTIME_IS_INDEFINITE(now)) return 0.0;

    return CMTimeGetSeconds(now);
}

- (NSTimeInterval)duration {
    // У потокового вещания длительность известна не сразу: пока плейлист
    // не прочитан, она неопределённая. До тех пор берём ту, что назвал
    // ВКонтакте, — иначе полоса прокрутки прыгает в начале песни.
    if (_item != nil) {
        CMTime whole = [_item duration];

        if (CMTIME_IS_VALID(whole) && !CMTIME_IS_INDEFINITE(whole)) {
            NSTimeInterval seconds = CMTimeGetSeconds(whole);
            if (seconds > 0.5) return seconds;
        }
    }

    return _current != nil ? (NSTimeInterval)_current.duration : 0.0;
}

- (void)notifyChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:VKAudioPlayerChangedNotification
                                                        object:self];
}

- (void)setQueue:(NSArray *)attachments {
    _queue = attachments;
}

#pragma mark - Системная шторка

/**
 * Что показывать на запертом экране и в шторке управления.
 *
 * MPNowPlayingInfoCenter есть с iOS 5, но ключ обложки
 * (MPMediaItemPropertyArtwork) принимает MPMediaItemArtwork, который
 * до iOS 10 создаётся только из готовой картинки. Поэтому обложка ставится
 * лишь тогда, когда она уже скачана: тянуть её ради шторки отдельно
 * не стоит — на медленной связи шторка обновится с опозданием на минуту.
 */
- (void)updateNowPlaying {
    Class center = NSClassFromString(@"MPNowPlayingInfoCenter");
    if (center == nil) return;

    // Обращение идёт через типизированный класс, а не через полученный
    // NSClassFromString: у Class селектор defaultCenter компилятор относит
    // к NSNotificationCenter, и сборка встаёт. Проверка выше от этого
    // не теряет смысла — она о наличии класса на этой системе.
    MPNowPlayingInfoCenter *shelf = [MPNowPlayingInfoCenter defaultCenter];

    if (_current == nil) {
        [shelf setNowPlayingInfo:nil];
        return;
    }

    NSMutableDictionary *info = [NSMutableDictionary dictionary];

    [info setObject:(_current.title != nil ? _current.title : @"")
             forKey:MPMediaItemPropertyTitle];
    [info setObject:(_current.subtitle != nil ? _current.subtitle : @"")
             forKey:MPMediaItemPropertyArtist];
    [info setObject:[NSNumber numberWithDouble:[self duration]]
             forKey:MPMediaItemPropertyPlaybackDuration];
    [info setObject:[NSNumber numberWithDouble:[self position]]
             forKey:MPNowPlayingInfoPropertyElapsedPlaybackTime];
    [info setObject:[NSNumber numberWithDouble:(self.playing ? 1.0 : 0.0)]
             forKey:MPNowPlayingInfoPropertyPlaybackRate];

    UIImage *cover = [VKImageLoader cachedImageForURL:_current.previewURL];
    if (cover != nil) {
        Class artworkClass = NSClassFromString(@"MPMediaItemArtwork");
        if (artworkClass != nil) {
            MPMediaItemArtwork *artwork = [[artworkClass alloc] initWithImage:cover];
            if (artwork != nil) {
                [info setObject:artwork forKey:MPMediaItemPropertyArtwork];
            }
        }
    }

    [shelf setNowPlayingInfo:info];
}

#pragma mark - Проигрывание

/**
 * Включить запись.
 *
 * Ничего никуда не скачивается: адрес ВКонтакте подменяется адресом
 * своего сервера на 127.0.0.1 (см. VKStreamServer.h), и дальше AVPlayer
 * сам решает, сколько читать вперёд. Раньше здесь качался весь файл
 * целиком — это значило ждать перед каждым нажатием и не иметь перемотки.
 */
/**
 * Скачанный файл этой записи, если он есть.
 *
 * Два случая. Первый — запись пришла из списка скачанного, там вместо
 * адреса сразу путь к файлу (см. VKMediaCache.h). Второй — обычная
 * запись из ленты или поиска, которую человек когда-то скачал: её
 * опознаём по владельцу и номеру.
 *
 * Скачанное всегда важнее сети: оно играет мгновенно, не тратит трафик
 * и — главное — работает, когда сети нет вовсе.
 */
+ (NSString *)savedFileFor:(VKAttachment *)attachment {
    if ([attachment.url hasPrefix:@"/"]
        && [[NSFileManager defaultManager] fileExistsAtPath:attachment.url]) {
        return attachment.url;
    }

    if ([VKMediaCache hasKind:VKMediaKindAudio attachment:attachment]) {
        return [VKMediaCache pathForKind:VKMediaKindAudio attachment:attachment];
    }

    return nil;
}

- (BOOL)isCurrent:(VKAttachment *)attachment {
    if (_current == nil || attachment == nil) return NO;

    if (attachment.itemId != 0) {
        return _current.itemId == attachment.itemId && _current.ownerId == attachment.ownerId;
    }

    return attachment.url.length > 0 && [_current.url isEqualToString:attachment.url];
}

- (void)playAttachment:(VKAttachment *)attachment {
    if (attachment == nil) return;

    NSString *saved = [[self class] savedFileFor:attachment];

    if (attachment.url.length == 0 && saved == nil) {
        /*
         * Записи без ссылки — обычное дело для вложений.
         *
         * В сообщениях и на стене ВКонтакте отдаёт песню одними
         * приметами: исполнитель, название, длительность, номер. Ссылки
         * там нет вовсе — её выдаёт audio.getById по номеру, и выдаёт
         * не всякому токену, а только обновлённому (см. VKAuth).
         *
         * Поэтому не сдаёмся молча, а спрашиваем ссылку и играем.
         */
        [self resolveAndPlay:attachment];
        return;
    }

    // Нажали на то же самое — это пауза, а не повтор с начала.
    if ([self isCurrent:attachment]) {
        [self togglePause];
        return;
    }

    [self teardownKeepingCurrent:YES];

    _current = attachment;
    _opening = YES;

    [self notifyChanged];
    [self updateNowPlaying];

    NSLog(@"[VK2U/звук] беру «%@ — %@», %ld с", attachment.subtitle,
          attachment.title, (long)attachment.duration);

    NSURL *source = nil;

    if (saved != nil) {
        // Скачанное отдаём проигрывателю прямо файлом, минуя раздачу
        // на 127.0.0.1: сеть тут не нужна вовсе, а значит и незачем
        // притворяться, будто она есть.
        NSLog(@"[VK2U/звук] играю скачанное: %@", [saved lastPathComponent]);
        source = [NSURL fileURLWithPath:saved];
    } else {
        NSString *local = [[VKStreamServer shared] addressForAudio:attachment.url];
        if (local != nil) source = [NSURL URLWithString:local];
    }

    _opening = NO;

    if (source == nil) {
        NSLog(@"[VK2U/звук] раздача не поднялась — играть негде");
        _current = nil;
        [self notifyChanged];
        return;
    }

    _item = [AVPlayerItem playerItemWithURL:source];
    [_item addObserver:self forKeyPath:@"status" options:0 context:VKAudioItemStatus];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(finished:)
                                                 name:AVPlayerItemDidPlayToEndTimeNotification
                                               object:_item];

    _player = [AVPlayer playerWithPlayerItem:_item];
    [_player play];

    [self startTicker];
    [self notifyChanged];

    // Обложку ищем сразу, не дожидаясь экрана плеера: она нужна
    // и системной шторке, а та спрашивает один раз.
    [VKCovers findCoverForTrack:attachment completion:^(NSString *address) {
        if (address.length == 0 || _current != attachment) return;

        [VKImageLoader loadURL:address completion:^(UIImage *image) {
            if (_current == attachment) [self updateNowPlaying];
        }];
    }];
}

/**
 * Спросить ссылку у сервера и заиграть.
 *
 * Номер записи для audio.getById собирается из владельца, номера
 * и ключа доступа — ровно как в ссылках вида audio-1_2_ключ.
 * Без ключа закрытые записи сервер не отдаёт.
 */
- (void)resolveAndPlay:(VKAttachment *)attachment {
    if (attachment.ownerId == 0 || attachment.itemId == 0) {
        NSLog(@"[VK2U/звук] у записи «%@» нет ни ссылки, ни номера", attachment.title);
        return;
    }

    NSString *identifier = [NSString stringWithFormat:@"%lld_%lld",
                            attachment.ownerId, attachment.itemId];

    if (attachment.accessKey.length > 0) {
        identifier = [identifier stringByAppendingFormat:@"_%@", attachment.accessKey];
    }

    NSLog(@"[VK2U/звук] ссылки нет, спрашиваю audio.getById %@", identifier);

    _current = attachment;
    _opening = YES;
    [self notifyChanged];

    NSDictionary *params = [NSDictionary dictionaryWithObject:identifier forKey:@"audios"];

    [[VKApi shared] call:@"audio.getById" params:params completion:^(id response, NSError *error) {
        NSDictionary *body = nil;

        if ([response isKindOfClass:[NSArray class]]) {
            body = VKJsonDictionaryAt((NSArray *)response, 0);
        } else {
            body = VKJsonDictionaryAt(VKJsonArray(response, @"items"), 0);
        }

        NSString *url = VKJsonString(body, @"url");

        _opening = NO;

        if (url.length == 0) {
            NSLog(@"[VK2U/звук] сервер ссылки не дал: %@",
                  error != nil ? [VKApi describeError:error] : @"пустой ответ");

            // Единственное, что тут может помочь, — обновлённый токен:
            // необновлённому ВКонтакте музыку не отдаёт вовсе.
            if (![VKAuth audioTokenRefreshed]) {
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    BOOL refreshed = [VKAuth refreshAudioToken];

                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (refreshed) [self resolveAndPlay:attachment];
                    });
                });
                return;
            }

            _current = nil;
            [self notifyChanged];
            return;
        }

        attachment.url = url;

        // Обложку сервер заодно присылает — в сообщении её не было.
        if (attachment.previewURL.length == 0) {
            NSDictionary *thumb = VKJsonDictionary(VKJsonDictionary(body, @"album"), @"thumb");
            attachment.previewURL = VKJsonString(thumb, @"photo_300");
        }

        // Сбрасываем текущую запись, иначе playAttachment сочтёт это
        // повторным нажатием и поставит на паузу.
        _current = nil;
        [self playAttachment:attachment];
    }];
}

- (void)observeValueForKeyPath:(NSString *)path
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    if (context != VKAudioItemStatus) {
        [super observeValueForKeyPath:path ofObject:object change:change context:context];
        return;
    }

    // Сообщение приходит с той очереди, на которой работает AVFoundation,
    // а трогать плеер и перерисовывать экраны можно только с главной.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (object != _item) return;

        if (_item.status == AVPlayerItemStatusFailed) {
            NSLog(@"[VK2U/звук] не открылось: %@", _item.error.localizedDescription);

            [self teardownKeepingCurrent:NO];
            [self notifyChanged];
            [self updateNowPlaying];
            return;
        }

        if (_item.status == AVPlayerItemStatusReadyToPlay) {
            NSLog(@"[VK2U/звук] пошло, длительность %.0f с", [self duration]);
            [self updateNowPlaying];
        }

        [self notifyChanged];
    });
}

- (void)finished:(NSNotification *)note {
    if (note.object != _item) return;
    [self next];
}

- (void)togglePause {
    if (_player == nil) return;

    if (self.playing) {
        [_player pause];
        [self stopTicker];
    } else {
        [_player play];
        [self startTicker];
    }

    [self notifyChanged];
    [self updateNowPlaying];
}

- (void)seekTo:(NSTimeInterval)position {
    if (_player == nil) return;

    NSTimeInterval whole = [self duration];
    NSTimeInterval target = MAX(0.0, whole > 0 ? MIN(position, whole - 0.5) : position);

    // Точность в сотую долю секунды: по умолчанию AVPlayer перематывает
    // к ближайшему опорному кадру, а у потокового звука это целый кусок —
    // десять секунд мимо того места, куда ткнули пальцем.
    [_player seekToTime:CMTimeMakeWithSeconds(target, 100)
        toleranceBefore:CMTimeMakeWithSeconds(0.01, 100)
         toleranceAfter:CMTimeMakeWithSeconds(0.01, 100)];

    [self notifyChanged];
    [self updateNowPlaying];
}

- (void)teardownKeepingCurrent:(BOOL)keep {
    [self stopTicker];

    if (_item != nil) {
        [_item removeObserver:self forKeyPath:@"status" context:VKAudioItemStatus];

        [[NSNotificationCenter defaultCenter]
            removeObserver:self
                      name:AVPlayerItemDidPlayToEndTimeNotification
                    object:_item];
    }

    [_player pause];
    _player = nil;
    _item = nil;
    _opening = NO;

    if (!keep) _current = nil;
}

- (void)stop {
    [self teardownKeepingCurrent:NO];
    [self notifyChanged];
    [self updateNowPlaying];
}

- (VKAttachment *)neighbourAt:(NSInteger)shift {
    if (_queue.count == 0 || _current == nil) return nil;

    NSUInteger index = [_queue indexOfObject:_current];
    if (index == NSNotFound) return nil;

    NSInteger next = (NSInteger)index + shift;
    if (next < 0 || next >= (NSInteger)_queue.count) return nil;

    return [_queue objectAtIndex:(NSUInteger)next];
}

/// Следующая — с оглядкой на перемешивание и повтор.
///
/// «Повтор одной» здесь означает именно повтор, а не перезапуск с того же
/// места: seekTo:0 для потока дешевле, чем открывать запись заново.
- (void)next {
    if (_repeatMode == 2 && _current != nil) {
        [self seekTo:0.0];
        if (!self.playing) [_player play];
        return;
    }

    VKAttachment *following = _shuffle ? [self randomNeighbour] : [self neighbourAt:1];

    if (following == nil && _repeatMode == 1 && _queue.count > 0) {
        following = [_queue objectAtIndex:0];     // список кончился — по кругу
    }

    if (following == nil) {
        [self stop];
        return;
    }

    [self playAttachment:following];
}

/// Случайная песня из очереди, но не та же самая: повтор одной и той же
/// при включённом «вразнобой» выглядит как поломка.
- (VKAttachment *)randomNeighbour {
    if (_queue.count == 0) return nil;
    if (_queue.count == 1) return [_queue objectAtIndex:0];

    NSUInteger current = [_queue indexOfObject:_current];
    NSUInteger pick = current;

    while (pick == current) {
        pick = (NSUInteger)arc4random_uniform((uint32_t)_queue.count);
    }

    return [_queue objectAtIndex:pick];
}

- (void)previous {
    // Первое нажатие в середине песни — к её началу, как у всех плееров;
    // и только с начала — к предыдущей.
    if (_player != nil && [self position] > 3.0) {
        [self seekTo:0.0];
        return;
    }

    VKAttachment *earlier = [self neighbourAt:-1];
    if (earlier == nil) {
        [self seekTo:0.0];
        return;
    }

    [self playAttachment:earlier];
}

#pragma mark - Отсчёт времени

/// Таймер живёт только пока играет: NSTimer на главной очереди не даёт
/// процессору спать, и держать его на паузе значило бы точить батарею
/// без всякой пользы.
- (void)startTicker {
    [self stopTicker];

    _ticker = [NSTimer scheduledTimerWithTimeInterval:VKAudioTick
                                               target:self
                                             selector:@selector(tick)
                                             userInfo:nil
                                              repeats:YES];
}

- (void)stopTicker {
    [_ticker invalidate];
    _ticker = nil;
}

- (void)tick {
    [self notifyChanged];
}

@end
