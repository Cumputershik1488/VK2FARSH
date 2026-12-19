//
//  VKConversationsViewController.h
//  VK2U — список диалогов.
//

#import "VKListViewController.h"

@class VKConversation;

@interface VKConversationsViewController : VKListViewController

/**
 * Если задано — экран работает выбором, а не переходом: по нажатию
 * на диалог он не открывается, а возвращается тому, кто спрашивал.
 * Так устроена пересылка сообщения: «куда переслать» — это тот же
 * список диалогов, только с другим исходом нажатия.
 */
@property (nonatomic, copy) void (^onPick)(VKConversation *conversation);

@end
