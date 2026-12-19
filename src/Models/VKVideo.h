//
//  VKVideo.h
//  VK2U — видеозапись целиком, со страницей, а не строкой в списке.
//
//  VKAttachment знает о записи ровно столько, сколько нужно списку:
//  название, превью, длительность. Здесь же всё остальное — описание,
//  счётчики, права и, главное, файлы по качествам.
//
//  Про файлы. video.get отдаёт словарь `files`, где ключи вида `mp4_480` —
//  это высота кадра, а значения — прямые ссылки, живущие недолго. Рядом
//  лежат `hls`, `dash_sep` и прочие, и их мы не берём: DASH старые iOS
//  не понимают вовсе, а HLS у видео (в отличие от музыки) не шифрован,
//  но и не нужен — mp4 с перемоткой по Range проще и надёжнее.
//
//  У внешних записей (YouTube, Rutube) файлов нет совсем: вместо них
//  `player` — страница с проигрывателем. Такие открываются в браузере,
//  своего проигрывателя для чужих площадок у нас нет.
//

#import <Foundation/Foundation.h>

@class VKAttachment;

@interface VKVideo : NSObject

@property (nonatomic, assign) long long ownerId;
@property (nonatomic, assign) long long videoId;
@property (nonatomic, copy) NSString *accessKey;

@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *text;          // описание
@property (nonatomic, assign) NSTimeInterval date;
@property (nonatomic, assign) NSInteger duration;

@property (nonatomic, assign) NSInteger views;
@property (nonatomic, assign) NSInteger commentsCount;
@property (nonatomic, assign) NSInteger likesCount;
@property (nonatomic, assign) NSInteger repostsCount;
@property (nonatomic, assign) BOOL userLikes;

@property (nonatomic, assign) BOOL canLike;
@property (nonatomic, assign) BOOL canComment;
@property (nonatomic, assign) BOOL canRepost;

@property (nonatomic, copy) NSString *previewURL;    // кадр покрупнее
@property (nonatomic, copy) NSString *playerURL;     // страница внешнего проигрывателя

/**
 * Запрет на показ, если сервер его назвал.
 *
 * Файлов у записи может не быть не потому, что она чужая, а потому,
 * что её ещё обрабатывают, или она закрыта возрастом, или удалена
 * правообладателем. Сервер в таких случаях присылает `restriction`
 * с готовым объяснением по-русски — своего придумывать не надо,
 * и «эту запись не получится показать» вместо него выглядело бы
 * поломкой приложения.
 */
@property (nonatomic, copy) NSString *restrictionTitle;
@property (nonatomic, copy) NSString *restrictionText;

/// Высота кадра → прямая ссылка. Ключи — NSNumber.
@property (nonatomic, strong) NSDictionary *files;

/**
 * Плейлист HLS — та же запись, нарезанная на куски.
 *
 * Для длинной записи он важнее файлов. У mp4 оглавление (moov) лежит
 * в конце, и проигрыватель, прежде чем показать первый кадр, прыгает
 * по файлу и вычитывает его кусками по восемь килобайт — на записи
 * в полтора часа это десятки обращений и полминуты ожидания.
 *
 * У HLS оглавление — сам плейлист: несколько килобайт текста, в котором
 * перечислены куски по десять секунд. Проигрыватель берёт первый кусок
 * и начинает, а остальное подтягивает по ходу.
 */
@property (nonatomic, copy) NSString *hlsURL;

+ (VKVideo *)videoFromJson:(NSDictionary *)json;

/// Строка «310674350_456241552_ключ» для video.get и ссылок.
- (NSString *)identifier;

/// Качества, которые сервер дал для этой записи, — от меньшего к большему.
/// Массив NSNumber; пустой, если запись внешняя.
- (NSArray *)qualities;

/**
 * Ссылка на нужное качество.
 *
 * Точного совпадения может и не быть: у одной записи есть 480p, у другой
 * только 360p и 720p. Тогда берётся ближайшее меньшее — лучше показать
 * похуже, чем не показать вовсе и заставить выбирать снова. Если меньшего
 * нет, берётся самое маленькое из имеющихся.
 */
- (NSString *)urlForQuality:(NSInteger)quality;

/// Какое качество на самом деле достанется по такому запросу.
- (NSInteger)qualityNearest:(NSInteger)quality;

/// Есть ли вообще что проигрывать своими силами.
- (BOOL)hasFiles;

@end
