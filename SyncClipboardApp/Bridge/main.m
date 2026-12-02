#import <UIKit/UIKit.h>
#import "SCTKeepAliveRuntime.h"

@implementation UIApplication (SCTLockScreenSupport)
- (BOOL)_supportedOnLockScreen {
    return YES;
}
@end

int main(int argc, char * argv[]) {
    @autoreleasepool {
        // 1. 抬高 Jetsam 内存限制，避免后台被 iPadOS 内存回收
        SCTElevateJetsamLimits();

        // 2. 初始化 FrontBoard System Shell 断言，使进程在切入后台或锁屏后不被 runningboardd 挂起
        SCTInitializeFrontBoardSystemShell();

        return UIApplicationMain(argc, argv, nil, @"AppDelegate");
    }
}
