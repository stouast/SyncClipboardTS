#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCTWidgetLauncher : NSObject

/// 通过 FrontBoardServices 私有接口在后台静默启动主程序（不跳前台、不打断用户当前操作）
+ (void)wakeHostAppInBackground:(NSString *)bundleIdentifier
                     completion:(void (^ _Nullable)(BOOL success, NSString * _Nullable errorMsg))completion
    NS_SWIFT_NAME(wakeHostAppInBackground(_:completion:));

/// 发送跨进程 Darwin 指令通知给正在后台运行的主程序
+ (void)postDarwinNotification:(NSString *)name NS_SWIFT_NAME(postDarwinNotification(_:));

/// 检测指定 PID 是否仍在运行（同一 mobile 用户态下 kill(pid, 0) 精确探测）
+ (BOOL)isProcessRunningWithPID:(int32_t)pid NS_SWIFT_NAME(isProcessRunning(pid:));

@end

NS_ASSUME_NONNULL_END
