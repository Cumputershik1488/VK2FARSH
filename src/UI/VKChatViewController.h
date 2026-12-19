//
//  VKChatViewController.h
//  VK2U — переписка.
//

#import <UIKit/UIKit.h>

@class VKUser;

@interface VKChatViewController : UIViewController

/// `peerId`: номер человека, отрицательный номер сообщества или
/// 2000000000 + номер беседы.
- (id)initWithPeerId:(long long)peerId title:(NSString *)title photo:(NSString *)photo;

@end
