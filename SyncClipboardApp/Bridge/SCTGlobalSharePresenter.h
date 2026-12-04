#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCTGlobalSharePresenter : NSObject

+ (instancetype)sharedPresenter NS_SWIFT_NAME(shared());

/// 在任意应用或桌面之上直接弹出原生系统分享菜单（无需切回主程序前台）。
/// @param items 待分享的条目数组（例如 NSURL / NSString / UIImage）
/// @param completion 分享菜单关闭（完成或取消）后的主线程回调
/// @return YES 表示已成功拉起全局分享宿主窗口；NO 表示当前处于锁屏等无法展示状态（调用方可回退至前台方案）
- (BOOL)presentActivityItems:(NSArray *)items
                  completion:(nullable void (^)(BOOL completed))completion NS_SWIFT_NAME(present(items:completion:));

/// 立即清理并收起当前可能正在展示的全局分享窗口
- (void)dismissIfNeeded NS_SWIFT_NAME(dismissIfNeeded());

@end

NS_ASSUME_NONNULL_END
