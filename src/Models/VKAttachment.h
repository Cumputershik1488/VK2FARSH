//
//  VKAttachment.h
//  VK2U — вложение: фотография, запись, музыка, документ, стикер, ссылка.
//
//  Один класс на все виды сразу. Разница между ними в том, что показывать
//  и что делать по нажатию, а не в устройстве данных: у всех есть заголовок,
//  подпись, картинка-превью и адрес.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, VKAttachmentType) {
    VKAttachmentTypeUnknown = 0,
    VKAttachmentTypePhoto,
    VKAttachmentTypeVideo,
    VKAttachmentTypeAudio,
    VKAttachmentTypeAudioMessage,   // голосовое
    VKAttachmentTypeDocument,
    VKAttachmentTypeSticker,
    VKAttachmentTypeLink,
    VKAttachmentTypeWall,           // запись со стены
    VKAttachmentTypePoll,
    VKAttachmentTypeGift,

    // Всё остальное, что ВКонтакте кладёт в attachments. Разделено
    // не по прихоти: у каждого свой значок, своя подпись и своё
    // поведение по нажатию.
    VKAttachmentTypeGraffiti,       // рисунок вместо сообщения
    VKAttachmentTypePlaylist,       // подборка музыки
    VKAttachmentTypePodcast,
    VKAttachmentTypeMarket,         // товар
    VKAttachmentTypeMarketAlbum,    // подборка товаров
    VKAttachmentTypeAlbum,          // фотоальбом
    VKAttachmentTypeStory,
    VKAttachmentTypeNarrative,      // сюжет из историй
    VKAttachmentTypeArticle,
    VKAttachmentTypeNote,
    VKAttachmentTypePage,           // вики-страница
    VKAttachmentTypeEvent,          // встреча
    VKAttachmentTypeCall,
    VKAttachmentTypeMoney,          // перевод или просьба о переводе
    VKAttachmentTypeTextLive,       // текстовая трансляция
    VKAttachmentTypeCards,          // карусель карточек
    VKAttachmentTypeVideoMessage,   // кружок
    VKAttachmentTypeCurator,        // исполнитель или куратор в музыке
    VKAttachmentTypeAction,         // кнопка под записью: «Перейти», «Поддержать»
    VKAttachmentTypeOther           // разобрано по общим признакам
};

@interface VKAttachment : NSObject

@property (nonatomic, assign) VKAttachmentType type;

@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;      // исполнитель, автор, подпись

/// Что открывать или проигрывать: mp3 у музыки, mp4 у видео, страница
/// у ссылки. У фотографии — сама фотография в наибольшем размере.
@property (nonatomic, copy) NSString *url;

/// Страница проигрывателя у видеозаписи. Нужна тогда, когда файла сервер
/// не даёт вовсе: у записей с YouTube и прочих внешних, у трансляций
/// и у чужих записей с ограничениями. Такие открываются в браузере.
@property (nonatomic, copy) NSString *playerURL;

/// Картинка для показа в ленте и в переписке.
@property (nonatomic, copy) NSString *previewURL;

/// Обложка покрупнее — для страницы плеера и системной шторки. В списке
/// она не нужна: тянуть картинку 1000×1000 в квадрат 44 точки значит
/// платить мегабайтом за каждую строку.
@property (nonatomic, copy) NSString *coverURL;

/// Название альбома у музыки — вторая строка в плеере по макету Figma.
/// nil, если песня не из альбома.
@property (nonatomic, copy) NSString *albumTitle;
@property (nonatomic, assign) CGFloat previewWidth;
@property (nonatomic, assign) CGFloat previewHeight;

@property (nonatomic, assign) NSInteger duration;     // секунды, у видео и музыки
@property (nonatomic, assign) unsigned long long size; // байты, у документов

/**
 * Запись, которую слушать не дают.
 *
 * У музыки это обычное дело: правообладатель закрывает её целиком
 * или для отдельных стран, и тогда в ответе стоит `content_restricted`,
 * а ссылки нет вовсе. Убирать такие записи из списка нельзя — они есть
 * и у самого ВКонтакте, и человек их там видел; надо показать, но
 * приглушённо, и объяснить при нажатии.
 */
@property (nonatomic, assign) BOOL restricted;

@property (nonatomic, assign) long long ownerId;
@property (nonatomic, assign) long long itemId;
@property (nonatomic, copy) NSString *accessKey;

/// Собирается из массива attachments, который есть и у сообщений,
/// и у записей на стене.
+ (NSArray *)attachmentsFromJson:(NSArray *)json;

/// Одна строка на всё вложение — то, что видно в списке диалогов вместо
/// текста: «Фотография», «Стикер», «Голосовое сообщение».
- (NSString *)summary;

/// Строка «photo-12345_678» для отправки этого вложения обратно.
- (NSString *)identifierForSending;

/// Лучший размер фотографии для показа шириной в `width` точек.
+ (NSString *)photoURLFromJson:(NSDictionary *)photo forWidth:(CGFloat)width;

/**
 * Какой ширины просить картинку для ленты и переписки.
 *
 * На телефоне — 604 точки, размер `x` у ВКонтакте. Это не скупость:
 * на iPhone 4 карточка ленты шириной в 320 точек, то есть 640 пикселей,
 * и разница между 604 и 1080 на ней почти не видна, а весит вдвое
 * больше и разбирается вдвое дольше.
 *
 * На планшете карточка во всю ширину экрана — от 768 точек, а на Retina
 * это ещё вдвое больше в пикселях. Там 604 растягиваются чуть не втрое
 * и выглядят мылом, поэтому размер берётся по самому экрану.
 */
+ (CGFloat)pictureWidth;

/// Попадает ли вложение в сетку снимков.
///
/// Это те же виды, что листаются в просмотрщике: настоящие фотографии,
/// граффити и документы-картинки. Запись, статья или товар в сетку
/// не идут — у них своё оформление с названием и кнопкой.
- (BOOL)showsInPhotoGrid;

/// Показывать ли это вложение крупной картинкой, а не строкой. Так решают
/// и лента, и переписка — чтобы решать одинаково.
- (BOOL)showsAsPicture;

/// Значок для строки вложения — один на ленту и переписку.
- (NSString *)iconName;

/// Рисовать ли поверх кадра кнопку воспроизведения и подпись, вместо
/// отдельной строки под ним (см. VKVideoOverlayView.h). Так показываются
/// видеозаписи и кружки — всё, что нажимают, чтобы посмотреть.
- (BOOL)showsAsVideoFrame;

/// Насколько высоко разрешено рисовать картинку в карточке записи.
/// У стикера и граффити свой предел: во всю ширину карточки они
/// выглядят нелепо, это мелкие рисунки, а не снимки.
- (CGFloat)maximumPictureHeight;

@end
