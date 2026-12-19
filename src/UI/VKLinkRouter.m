//
//  VKLinkRouter.m
//

#import "VKLinkRouter.h"
#import "VKAttachment.h"
#import "VKPostPageViewController.h"
#import "VKProfileViewController.h"
#import "VKFriendsViewController.h"

@implementation VKLinkRouter

/// vk.ru, vk.com и их поддомены: m., www. — всё это один и тот же сайт.
+ (BOOL)isVKHost:(NSString *)host {
    NSString *name = [host lowercaseString];

    return [name isEqualToString:@"vk.ru"] || [name isEqualToString:@"vk.com"]
        || [name hasSuffix:@".vk.ru"] || [name hasSuffix:@".vk.com"];
}

/**
 * «wall-36741297_781600» → владелец и номер.
 *
 * NSScanner, а не регулярное выражение: NSRegularExpression есть с iOS 4,
 * но ради двух чисел через подчёркивание он избыточен. Минус у владельца
 * сканер понимает сам — у сообществ номера отрицательные.
 */
+ (BOOL)parse:(NSString *)text
       prefix:(NSString *)prefix
        owner:(long long *)owner
         item:(long long *)item {

    if (![text hasPrefix:prefix]) return NO;

    NSScanner *scanner = [NSScanner scannerWithString:[text substringFromIndex:prefix.length]];
    long long first = 0;
    long long second = 0;

    if (![scanner scanLongLong:&first]) return NO;
    if (![scanner scanString:@"_" intoString:NULL]) return NO;
    if (![scanner scanLongLong:&second]) return NO;
    if (first == 0 || second <= 0) return NO;

    *owner = first;
    *item = second;
    return YES;
}

/// «id731402640» → 731402640; «club208135672» → −208135672.
+ (long long)pageFrom:(NSString *)text {
    NSArray *people = [NSArray arrayWithObjects:@"id", nil];
    NSArray *communities = [NSArray arrayWithObjects:@"club", @"public", @"event", nil];

    for (NSString *prefix in people) {
        if (![text hasPrefix:prefix]) continue;

        long long value = 0;
        NSScanner *scanner = [NSScanner scannerWithString:[text substringFromIndex:prefix.length]];
        if ([scanner scanLongLong:&value] && [scanner isAtEnd] && value > 0) return value;
    }

    for (NSString *prefix in communities) {
        if (![text hasPrefix:prefix]) continue;

        long long value = 0;
        NSScanner *scanner = [NSScanner scannerWithString:[text substringFromIndex:prefix.length]];
        if ([scanner scanLongLong:&value] && [scanner isAtEnd] && value > 0) return -value;
    }

    return 0;
}

/**
 * Что открывать — по порядку.
 *
 * Сначала то, на что указывает запрос: лента с прокруткой к записи
 * (`feed?…&scroll_to=wall1_2`) и окно поверх страницы (`?w=wall1_2`).
 * Путь у таких адресов — сама лента или страница, и открывать надо
 * не их, а то, к чему они ведут. Потом — первая часть пути.
 */
+ (NSArray *)candidatesIn:(NSURL *)url {
    NSMutableArray *found = [NSMutableArray array];

    for (NSString *pair in [url.query componentsSeparatedByString:@"&"]) {
        NSRange equals = [pair rangeOfString:@"="];
        if (equals.location == NSNotFound) continue;

        NSString *key = [pair substringToIndex:equals.location];
        NSString *value = [[pair substringFromIndex:equals.location + 1]
                           stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];

        if (value.length > 0 && ([key isEqualToString:@"w"] || [key isEqualToString:@"z"]
                                 || [key isEqualToString:@"scroll_to"])) {
            [found addObject:value];
        }
    }

    NSArray *parts = [url.path componentsSeparatedByString:@"/"];

    for (NSString *part in parts) {
        if (part.length > 0) {
            [found addObject:part];
            break;
        }
    }

    return found;
}

+ (BOOL)openAddress:(NSString *)address from:(UIViewController *)host {
    if (address.length == 0 || host.navigationController == nil) return NO;

    NSURL *url = [NSURL URLWithString:address];
    if (url == nil || ![self isVKHost:url.host]) return NO;

    for (NSString *candidate in [self candidatesIn:url]) {
        long long owner = 0;
        long long item = 0;

        // Запись. Ответ в обсуждении (`?reply=…&thread=…`) тоже ведёт
        // сюда: промотать к самому комментарию страница не умеет, но
        // запись с комментариями — то, что человек и хотел увидеть.
        if ([self parse:candidate prefix:@"wall" owner:&owner item:&item]) {
            VKAttachment *post = [[VKAttachment alloc] init];
            post.type = VKAttachmentTypeWall;
            post.ownerId = owner;
            post.itemId = item;

            NSLog(@"[VK2U/ссылка] %@ → запись %lld_%lld", address, owner, item);

            [host.navigationController pushViewController:
                [[VKPostPageViewController alloc] initWithAttachment:post] animated:YES];
            return YES;
        }

        // Дни рождения ведут в календарь друзей (`friends?w=calendar`).
        // Календаря у нас нет, но список друзей — ровно те, о ком речь.
        if ([candidate isEqualToString:@"friends"]) {
            NSLog(@"[VK2U/ссылка] %@ → друзья", address);

            VKFriendsViewController *friends = [[VKFriendsViewController alloc] init];
            friends.showsMenuButton = NO;

            [host.navigationController pushViewController:friends animated:YES];
            return YES;
        }

        long long page = [self pageFrom:candidate];

        if (page != 0) {
            NSLog(@"[VK2U/ссылка] %@ → страница %lld", address, page);

            [host.navigationController pushViewController:
                [[VKProfileViewController alloc] initWithUserId:page] animated:YES];
            return YES;
        }
    }

    NSLog(@"[VK2U/ссылка] %@ — своего экрана нет", address);
    return NO;
}

+ (void)open:(NSString *)address from:(UIViewController *)host {
    if ([self openAddress:address from:host]) return;

    NSURL *url = [NSURL URLWithString:address];
    if (url != nil) [[UIApplication sharedApplication] openURL:url];
}

@end
