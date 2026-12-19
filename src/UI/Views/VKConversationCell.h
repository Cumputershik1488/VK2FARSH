//
//  VKConversationCell.h
//  VK2U — строка списка диалогов.
//

#import <UIKit/UIKit.h>

@class VKConversation;

@interface VKConversationCell : UITableViewCell

+ (CGFloat)height;

- (void)fillWithConversation:(VKConversation *)conversation;

@end
