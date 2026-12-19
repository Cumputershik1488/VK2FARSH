//
//  VKVideoViewController.h
//  VK2U — список видеозаписей.
//

#import "VKListViewController.h"

@interface VKVideoViewController : VKListViewController

- (id)initWithOwnerId:(long long)ownerId;

/// Отдельный альбом: у каталога и у страниц сообществ видеозаписи
/// разложены по альбомам, и открывается альбом тем же списком.
- (id)initWithOwnerId:(long long)ownerId albumId:(long long)albumId title:(NSString *)title;

@end
