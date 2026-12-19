//
//  VKPhotoViewerController.h
//  VK2U — просмотр фотографий во весь экран.
//

#import <UIKit/UIKit.h>

@interface VKPhotoViewerController : UIViewController

/// `attachments` — массив VKAttachment с фотографиями; листаются вбок.
- (id)initWithAttachments:(NSArray *)attachments startIndex:(NSInteger)index;

@end
