//
//  VKPhotoGridViewController.h
//  VK2U — сетка фотографий альбома.
//

#import "VKListViewController.h"

@interface VKPhotoGridViewController : VKListViewController
- (id)initWithOwnerId:(long long)ownerId albumId:(NSString *)albumId title:(NSString *)title;
@end
