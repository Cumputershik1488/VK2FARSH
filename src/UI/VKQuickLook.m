//
//  VKQuickLook.m
//

#import "VKQuickLook.h"

@implementation VKQuickLook {
    NSURL *_file;
}

+ (BOOL)canShowFileAtPath:(NSString *)path {
    if (path.length == 0) return NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return NO;

    return [self understandsPath:path];
}

+ (BOOL)understandsPath:(NSString *)path {
    if (path.length == 0) return NO;

    return [QLPreviewController canPreviewItem:[NSURL fileURLWithPath:path]];
}

+ (BOOL)showFileAtPath:(NSString *)path from:(UIViewController *)host {
    BOOL can = [self canShowFileAtPath:path];

    // Что за файл и взялась ли за него система — в журнал: когда просмотр
    // не складывается, сама она говорит только «не удалось открыть».
    NSDictionary *about = [[NSFileManager defaultManager] attributesOfItemAtPath:path
                                                                          error:NULL];
    NSLog(@"[VK2U/просмотр] %@ (%@ Б): %@", [path lastPathComponent],
          [about objectForKey:NSFileSize], can ? @"берётся" : @"не берётся");

    if (host == nil || !can) return NO;

    VKQuickLook *preview = [[VKQuickLook alloc] init];
    preview->_file = [NSURL fileURLWithPath:path];
    preview.dataSource = preview;

    // Показывается поверх всего: у просмотрщика свои полосы сверху
    // и снизу с кнопкой «Готово», и внутрь чужой навигации он
    // не просится.
    if ([host respondsToSelector:@selector(presentViewController:animated:completion:)]) {
        [host presentViewController:preview animated:YES completion:NULL];
    } else {
        [host presentModalViewController:preview animated:YES];
    }

    return YES;
}

#pragma mark - Что показывать

- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)controller {
    return _file != nil ? 1 : 0;
}

- (id<QLPreviewItem>)previewController:(QLPreviewController *)controller
                    previewItemAtIndex:(NSInteger)index {
    return _file;
}

@end
