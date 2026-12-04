#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif
void SCTElevateJetsamLimits(void);
void SCTInitializeFrontBoardSystemShell(void);
#ifdef __cplusplus
}
#endif

@interface SCTKeepAliveRuntime : NSObject

+ (instancetype)sharedRuntime NS_SWIFT_NAME(shared());

/// 启用或关闭静音混音音频辅助保活（不影响其他影音播放）
- (void)setSilentAudioKeepAliveEnabled:(BOOL)enabled NS_SWIFT_NAME(setSilentAudioKeepAliveEnabled(_:));

/// 注册跨进程 Darwin 通知监听（返回 token，可用于取消）
- (int)registerDarwinNotification:(NSString *)name handler:(void (^)(void))handler NS_SWIFT_NAME(registerDarwinNotification(_:handler:));

/// 发送跨进程 Darwin 通知
- (void)postDarwinNotification:(NSString *)name NS_SWIFT_NAME(postDarwinNotification(_:));

/// 将当前应用从后台拉回前台（用于点击悬浮弹窗分享按钮时稳定弹出系统分享面板）
- (void)activateAppToForegroundWithCompletion:(void (^ _Nullable)(BOOL success))completion NS_SWIFT_NAME(activateAppToForeground(_:));

@end

NS_ASSUME_NONNULL_END
