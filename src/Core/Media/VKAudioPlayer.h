//
//  VKAudioPlayer.h
//  VK2U — проигрывание музыки и голосовых.
//
//  Один плеер на всё приложение: список музыки, полоса внизу экрана,
//  страница плеера, кнопки в боковом меню и системная шторка показывают
//  и дёргают одно и то же. Поэтому он одиночка, а все, кому нужно знать
//  о переменах, слушают VKAudioPlayerChangedNotification.
//
//  Файл сначала скачивается целиком и только потом отдаётся проигрывателю.
//  Иначе никак: AVPlayer с потоковым чтением по сети ходит мимо нас —
//  через системный TLS, которому сертификаты CDN ВКонтакте неизвестны
//  (см. VKTls.h). На iOS 5 это тишина без всяких объяснений.
//
//  Плата за это — ожидание в несколько секунд на первой песне. Зато
//  дослушанное лежит в кэше и второй раз играет сразу.
//

#import <Foundation/Foundation.h>

@class VKAttachment;

/// Что-то изменилось: началось, кончилось, встало на паузу, сменилась
/// песня. Полоса плеера и страница плеера на это перерисовываются.
extern NSString *const VKAudioPlayerChangedNotification;

@interface VKAudioPlayer : NSObject

+ (VKAudioPlayer *)shared;

/// Что играет сейчас (nil — ничего).
@property (nonatomic, readonly) VKAttachment *current;
@property (nonatomic, readonly) BOOL playing;
@property (nonatomic, readonly) BOOL loading;

/// Где мы в песне и сколько она всего — для полосы прокрутки.
@property (nonatomic, readonly) NSTimeInterval position;
@property (nonatomic, readonly) NSTimeInterval duration;

/// Играть вложение. Повторный вызов на том же — пауза и продолжение.
- (void)playAttachment:(VKAttachment *)attachment;

/// Та ли это запись, что звучит сейчас. Отдельным методом, потому что
/// сравнивать приходится не только по ссылке: у скачанной записи ссылкой
/// служит путь к файлу, и у одной и той же песни из списка и из кеша
/// он разный.
- (BOOL)isCurrent:(VKAttachment *)attachment;

/// Очередь: список, из которого играем, — по концу песни берётся следующая.
- (void)setQueue:(NSArray *)attachments;

/// Играть вразнобой. Перемешивается не сам список (в нём порядок нужен
/// глазам), а выбор следующей песни.
@property (nonatomic, assign) BOOL shuffle;

/// Повтор: 0 — нет, 1 — весь список по кругу, 2 — одна песня.
@property (nonatomic, assign) NSInteger repeatMode;

- (void)togglePause;
- (void)stop;
- (void)next;
- (void)previous;

/// Перевести в заданное место песни.
- (void)seekTo:(NSTimeInterval)position;

@end
