//
//  VKVideoPlayer.m
//

#import "VKVideoPlayer.h"
#import "VKAttachment.h"
#import "VKVideoPageViewController.h"
#import "VKImageLoader.h"

#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import "VKTheme.h"
#import "VKNavigationController.h"

/// Что играет прямо сейчас. Ссылка обычная, не слабая: страница снимает
/// проигрыватель, уходя, и оба конца видны здесь же.
static AVPlayer *gActive = nil;
static NSString *gActiveTitle = nil;
static NSString *gActiveCover = nil;

@implementation VKVideoPlayer

+ (void)showMessage:(NSString *)message {
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:nil
                                                    message:message
                                                   delegate:nil
                                          cancelButtonTitle:@"Понятно"
                                          otherButtonTitles:nil];
    [alert show];
}

#pragma mark - Открытие

+ (void)playAttachment:(VKAttachment *)attachment from:(UIViewController *)controller {
    if (attachment == nil || controller == nil) return;

    VKVideoPageViewController *page =
        [[VKVideoPageViewController alloc] initWithAttachment:attachment];

    // Страница нужна в стопке: с неё возвращаются назад к списку.
    // Модально её показывать пришлось бы только там, где стопки нет,
    // а таких мест в приложении не осталось.
    if (controller.navigationController != nil) {
        [controller.navigationController pushViewController:page animated:YES];
        return;
    }

    UINavigationController *wrapper =
        [[VKNavigationController alloc] initWithRootViewController:page];
    [VKTheme applyToNavigationBar:wrapper.navigationBar];

    if ([controller respondsToSelector:@selector(presentViewController:animated:completion:)]) {
        [controller presentViewController:wrapper animated:YES completion:NULL];
    } else {
        [controller presentModalViewController:wrapper animated:YES];
    }
}

/// Внешняя запись — в браузер. Своего проигрывателя для чужих площадок
/// у нас нет: там страница с JavaScript, а не файл.
+ (void)openExternal:(NSString *)address {
    NSLog(@"[VK2U/видео] отдаю браузеру %@", address);

    NSURL *url = [NSURL URLWithString:address];
    if (url == nil) {
        [self showMessage:@"Эту запись не получится показать"];
        return;
    }

    [[UIApplication sharedApplication] openURL:url];
}

#pragma mark - Запертый экран

+ (void)attach:(AVPlayer *)player title:(NSString *)title cover:(NSString *)cover {
    if (player == nil) return;

    gActive = player;
    gActiveTitle = [title copy];
    gActiveCover = [cover copy];

    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];

    // Кадр для шторки обычно уже в памяти — его показывала сама страница.
    // Если нет, попросим и поправим шторку, когда придёт.
    if (cover.length > 0 && [VKImageLoader cachedImageForURL:cover] == nil) {
        [VKImageLoader loadURL:cover completion:^(UIImage *image) {
            if (image != nil) [VKVideoPlayer refreshNowPlaying];
        }];
    }

    [self refreshNowPlaying];
}

+ (void)detach:(AVPlayer *)player {
    // Именно тот, который отмечали: страница может закрыться уже после
    // того, как другая успела отметить свой.
    if (player == nil || player != gActive) return;

    gActive = nil;
    gActiveTitle = nil;
    gActiveCover = nil;

    [self refreshNowPlaying];
}

/**
 * Что показать на запертом экране, пока идёт запись.
 *
 * Зовётся не по таймеру, а на каждое изменение: начали, встали, перемотали.
 * Шторка сама двигает стрелку времени, зная скорость и точку отсчёта, —
 * обновлять её ежесекундно не нужно.
 */
+ (void)refreshNowPlaying {
    Class center = NSClassFromString(@"MPNowPlayingInfoCenter");
    if (center == nil) return;

    MPNowPlayingInfoCenter *shelf = [MPNowPlayingInfoCenter defaultCenter];

    if (gActive == nil) {
        [shelf setNowPlayingInfo:nil];
        return;
    }

    NSMutableDictionary *info = [NSMutableDictionary dictionary];

    [info setObject:(gActiveTitle.length > 0 ? gActiveTitle : @"Видеозапись")
             forKey:MPMediaItemPropertyTitle];
    [info setObject:@"Видеозапись" forKey:MPMediaItemPropertyArtist];

    Float64 duration = CMTimeGetSeconds(gActive.currentItem.duration);
    if (duration == duration && duration > 0) {
        [info setObject:[NSNumber numberWithDouble:duration]
                 forKey:MPMediaItemPropertyPlaybackDuration];
    }

    Float64 now = CMTimeGetSeconds([gActive currentTime]);
    if (now == now && now >= 0) {
        [info setObject:[NSNumber numberWithDouble:now]
                 forKey:MPNowPlayingInfoPropertyElapsedPlaybackTime];
    }

    [info setObject:[NSNumber numberWithDouble:(gActive.rate > 0.01 ? 1.0 : 0.0)]
             forKey:MPNowPlayingInfoPropertyPlaybackRate];

    // Кадр записи там, где у музыки обложка. Ставится только готовый:
    // MPMediaItemArtwork до iOS 10 создаётся из картинки, а не из адреса,
    // и тянуть её ради шторки отдельно незачем.
    UIImage *cover = [VKImageLoader cachedImageForURL:gActiveCover];

    if (cover != nil) {
        Class artworkClass = NSClassFromString(@"MPMediaItemArtwork");

        if (artworkClass != nil) {
            MPMediaItemArtwork *artwork = [[artworkClass alloc] initWithImage:cover];
            if (artwork != nil) [info setObject:artwork forKey:MPMediaItemPropertyArtwork];
        }
    }

    [shelf setNowPlayingInfo:info];
}

+ (BOOL)isActive { return gActive != nil; }

+ (void)togglePause {
    if (gActive == nil) return;

    if (gActive.rate > 0.01) {
        [gActive pause];
    } else {
        [gActive play];
    }

    [self refreshNowPlaying];
}

+ (void)stop {
    if (gActive == nil) return;

    [gActive pause];
    [self refreshNowPlaying];
}

@end
