//
//  main.m
//  VK2U
//

#import <UIKit/UIKit.h>
#import "VKAppDelegate.h"
#import "VKCrash.h"

int main(int argc, char *argv[]) {
    @autoreleasepool {
        // До всего остального: падение на запуске — тоже падение,
        // и причину его хочется видеть не меньше прочих.
        VKCrashInstall();

        return UIApplicationMain(argc, argv, nil, NSStringFromClass([VKAppDelegate class]));
    }
}
