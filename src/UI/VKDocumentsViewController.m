//
//  VKDocumentsViewController.m
//

#import "VKDocumentsViewController.h"
#import "VKAttachment.h"
#import "VKApi.h"
#import "VKJson.h"
#import "VKTheme.h"
#import "VKIcons.h"
#import "VKMediaCache.h"
#import "VKDownloader.h"
#import "VKAttachmentOpener.h"

@implementation VKDocumentsViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Документы";
    self.tableView.rowHeight = 58.0;
}

- (void)fetchFromOffset:(NSInteger)offset
             completion:(void (^)(NSArray *items, BOOL hasMore, NSError *error))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)self.pageSize] forKey:@"count"];
    [params setObject:[NSString stringWithFormat:@"%ld", (long)offset] forKey:@"offset"];

    [[VKApi shared] call:@"docs.get" params:params completion:^(id response, NSError *error) {
        if (![response isKindOfClass:[NSDictionary class]]) {
            completion(nil, NO, error);
            return;
        }

        NSArray *items = VKJsonArray(response, @"items");
        NSMutableArray *documents = [NSMutableArray array];

        // docs.get отдаёт документы без обёртки, в которой они приходят
        // вложениями. Обёртку добавляем сами — дальше они живут наравне
        // с остальными вложениями и разбираются тем же кодом.
        for (NSUInteger i = 0; i < items.count; i++) {
            NSDictionary *body = VKJsonDictionaryAt(items, i);
            if (body == nil) continue;

            NSDictionary *wrapper = [NSDictionary dictionaryWithObjectsAndKeys:
                                     @"doc", @"type", body, @"doc", nil];

            NSArray *parsed = [VKAttachment attachmentsFromJson:
                               [NSArray arrayWithObject:wrapper]];

            if (parsed.count > 0) [documents addObject:[parsed objectAtIndex:0]];
        }

        NSInteger total = VKJsonInteger(response, @"count");
        completion(documents, offset + (NSInteger)documents.count < total, nil);
    }];
}

- (NSString *)emptyMessage {
    return @"Документов нет";
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"document";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:identifier];
        cell.textLabel.font = [UIFont systemFontOfSize:15.0];
        cell.detailTextLabel.font = [VKTheme subtitleFont];
        cell.detailTextLabel.textColor = [VKTheme secondaryText];
    }

    VKAttachment *document = [self.items objectAtIndex:indexPath.row];

    cell.textLabel.text = document.title;
    cell.detailTextLabel.text = document.subtitle;
    cell.imageView.image = [VKIcons iconNamed:@"doc" size:28.0 color:[VKTheme blue]];

    cell.accessoryView = [self accessoryForDocument:document];

    return cell;
}

/**
 * Что стоит справа в строке.
 *
 * Три состояния: кнопка «скачать», колесо на время загрузки и приглушённый
 * значок у того, что уже лежит на устройстве. Четвёртого не надо:
 * открывается документ нажатием на саму строку, и отдельной кнопки
 * «открыть» здесь быть не должно.
 */
- (UIView *)accessoryForDocument:(VKAttachment *)document {
    if ([VKDownloader isDownloading:document]) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
            initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
        [spinner startAnimating];
        return spinner;
    }

    if ([VKMediaCache hasKind:VKMediaKindDocument attachment:document]) {
        UIImageView *mark = [[UIImageView alloc] initWithImage:
            [VKIcons iconNamed:@"download" size:20.0 color:[VKTheme secondaryText]]];
        mark.frame = CGRectMake(0, 0, 32, 32);
        mark.contentMode = UIViewContentModeCenter;
        return mark;
    }

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(0, 0, 44, 44);

    [button setImage:[VKIcons iconNamed:@"download" size:22.0 color:[VKTheme blue]]
            forState:UIControlStateNormal];
    [button addTarget:self action:@selector(saveTapped:)
     forControlEvents:UIControlEventTouchUpInside];

    // Строку кнопка не знает, а узнать надо: ищем её по положению кнопки
    // в таблице — так не приходится ни хранить номера в тегах, ни держать
    // ссылку на документ в самой кнопке.
    return button;
}

- (void)saveTapped:(UIButton *)button {
    CGPoint point = [button convertPoint:CGPointMake(button.bounds.size.width / 2.0,
                                                     button.bounds.size.height / 2.0)
                                  toView:self.tableView];

    NSIndexPath *path = [self.tableView indexPathForRowAtPoint:point];
    if (path == nil || path.row >= (NSInteger)self.items.count) return;

    VKAttachment *document = [self.items objectAtIndex:path.row];
    if (document.url.length == 0) return;

    [self download:document];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    VKAttachment *document = [self.items objectAtIndex:indexPath.row];
    if (document.url.length == 0) return;

    [self open:document];
}

#pragma mark - Открытие

/// Правило одно на всё приложение — оно в VKAttachmentOpener: и здесь,
/// и в переписке, и в ленте документ должен открываться одинаково.
- (void)open:(VKAttachment *)document {
    __weak VKDocumentsViewController *screen = self;

    [VKAttachmentOpener openDocument:document from:self completion:^{
        [screen.tableView reloadData];
    }];

    // Колесо вместо кнопки: загрузка идёт долго, и без этого кажется,
    // что нажатие не сработало.
    [self.tableView reloadData];
}

/// Скачать, не открывая: нажали на кнопку в строке.
- (void)download:(VKAttachment *)document {
    __weak VKDocumentsViewController *screen = self;

    [VKDownloader document:document completion:^(BOOL ok) {
        [screen.tableView reloadData];

        if (!ok) [screen say:@"Не получилось скачать документ"];
    }];

    [self.tableView reloadData];
}

- (void)say:(NSString *)text {
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:nil
                                                    message:text
                                                   delegate:nil
                                          cancelButtonTitle:@"Понятно"
                                          otherButtonTitles:nil];
    [alert show];
}

@end
