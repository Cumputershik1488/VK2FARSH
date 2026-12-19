//
//  VKMediaCache.h
//  VK2U — то, что человек скачал себе.
//
//  Отличается от кэша картинок (VKImageLoader) тем, что сюда ничего
//  не попадает само: только по нажатию кнопки «скачать». Поэтому здесь
//  есть и опись — название, исполнитель, длительность, — без неё
//  скачанная песня в списке выглядела бы именем файла.
//
//  Лежит всё в Caches, по папке на вид: `audio`, `documents`. Система
//  вправе эту папку очистить, когда на устройстве кончится место, —
//  и это правильно: скачанное всегда можно взять заново, а место
//  на iPhone 4 кончается быстрее, чем терпение.
//
//  Имя файла — «владелец_номер» плюс расширение. Не название: названия
//  повторяются, содержат косые черты и бывают на языках, которых
//  файловая система тех лет не ждала.
//

#import <Foundation/Foundation.h>

@class VKAttachment;

typedef NS_ENUM(NSInteger, VKMediaKind) {
    VKMediaKindAudio = 0,
    VKMediaKindDocument
};

@interface VKMediaCache : NSObject

/// Куда лёг бы этот файл. Существует он или нет — отдельный вопрос.
+ (NSString *)pathForKind:(VKMediaKind)kind attachment:(VKAttachment *)attachment;

/// Уже скачано.
+ (BOOL)hasKind:(VKMediaKind)kind attachment:(VKAttachment *)attachment;

/// Положить скачанное и запомнить, что это было.
+ (BOOL)save:(NSData *)data kind:(VKMediaKind)kind attachment:(VKAttachment *)attachment;

/// Выбросить одно.
+ (void)removeKind:(VKMediaKind)kind attachment:(VKAttachment *)attachment;

/**
 * Что скачано из этого вида — вложениями, как они пришли с сервера.
 *
 * Собирается из описи, а не из имён файлов: по «-2000_456239017.mp3»
 * не скажешь ни названия, ни исполнителя. У каждого вложения проставлен
 * `url` — путь к файлу на устройстве, так что список играется и без сети.
 */
+ (NSArray *)storedOfKind:(VKMediaKind)kind;

/// Сколько всего занято.
+ (unsigned long long)size;

/// Стереть всё скачанное вместе с описью.
+ (void)clear;

@end
