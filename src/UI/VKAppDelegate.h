//
//  VKAppDelegate.h
//  VK2U
//

#import <UIKit/UIKit.h>

@class VKDrawerController;

@interface VKAppDelegate : UIResponder <UIApplicationDelegate>

@property (nonatomic, strong) UIWindow *window;

/// Корневой экран приложения, когда вход выполнен. Через него открываются
/// разделы из бокового меню.
@property (nonatomic, strong) VKDrawerController *drawer;

+ (VKAppDelegate *)shared;

@end
