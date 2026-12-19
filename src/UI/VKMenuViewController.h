//
//  VKMenuViewController.h
//  VK2U — содержимое бокового меню.
//

#import <UIKit/UIKit.h>

@class VKDrawerController;

typedef NS_ENUM(NSInteger, VKSection) {
    VKSectionNews = 0,
    VKSectionAnswers,
    VKSectionMessages,
    VKSectionFriends,
    VKSectionGroups,
    VKSectionPhotos,
    VKSectionVideo,
    VKSectionAudio,
    VKSectionDocuments,
    VKSectionAbout
};

@interface VKMenuViewController : UIViewController

/// Кто нас показывает — ему и говорим, какой раздел открыть.
@property (nonatomic, weak) VKDrawerController *drawer;

/// Экран раздела. Собран здесь, а не в делегате приложения, потому что
/// список разделов — тоже его дело.
+ (UIViewController *)controllerForSection:(VKSection)section;

/// Открыть раздел так, будто его выбрали в меню: с отметкой в списке.
/// Нужно после смены оформления — экраны собираются заново, а человек
/// должен остаться в настройках, где он переключатель и нажал.
- (void)openSection:(VKSection)section;

@end
