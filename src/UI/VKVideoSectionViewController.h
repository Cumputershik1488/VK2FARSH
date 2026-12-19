//
//  VKVideoSectionViewController.h
//  VK2U — один раздел каталога ВК Видео.
//
//  Раздел приходит блоками: «Продолжить просмотр», «Рекомендации»,
//  «Новинки». Каждый блок — это заголовок и десяток записей, и лежат они
//  в ответе порознь: блок ссылается на записи номерами вида
//  «-85484984_456246937», а сами записи — отдельным списком (видно
//  в дампе vkk1.har).
//
//  Заголовки и записи здесь складываются в один список вперемешку:
//  заголовок — строка, запись — вложение. Так удалось обойтись общим
//  предком для списков, не заводя таблицу с настоящими секциями, где
//  у каждой своя нумерация и своя подгрузка.
//
//  От этого экрана наследуется и сам каталог (VKVideoCatalogViewController):
//  разбор блоков и ячейки у них общие, разница только в том, что каталог
//  показывает список разделов, а не их содержимое.
//

#import "VKListViewController.h"

@class VKAttachment;

@interface VKVideoSectionViewController : VKListViewController

/// `section` — номер раздела из каталога (catalog.getVideo).
- (id)initWithSection:(NSString *)section title:(NSString *)title;

/// И номер, и адрес сразу: у разделов оглавления есть оба, а какой из них
/// примет сервер — выясняется только на месте (см. .m, «способы спросить»).
- (id)initWithSection:(NSString *)section link:(NSString *)link title:(NSString *)title;

/// Подстраница раздела — «Закладки», «Загруженные», «Мне нравится».
/// В ответе они приходят ссылками с адресом вместо номера, и открывается
/// такая страница тем же catalog.getSection, только по адресу.
- (id)initWithLink:(NSString *)address title:(NSString *)title;

/// Версия API для catalog.*: она отличается от общей, см. .m.
+ (NSString *)catalogVersion;

#pragma mark - Для наследника

/// Блоки ответа catalog.* → список из заголовков и записей.
- (NSArray *)rowsFromCatalog:(id)response;

/// Одна запись каталога во вложение. nil, если запись недоступна.
- (VKAttachment *)videoFrom:(NSDictionary *)body;

/// Короткий пересказ ответа для журнала: какие ключи и сколько в них.
- (NSString *)describe:(id)response;

/// Ячейка-заголовок раздела внутри списка.
- (UITableViewCell *)headerCellWith:(NSString *)title in:(UITableView *)tableView;

/// Ячейка записи.
- (UITableViewCell *)videoCellWith:(VKAttachment *)video in:(UITableView *)tableView;

@end
