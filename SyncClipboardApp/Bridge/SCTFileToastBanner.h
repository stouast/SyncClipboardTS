#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCTFileToastBanner : NSObject

+ (instancetype)sharedBanner NS_SWIFT_NAME(shared());

/// 在系统屏幕正上方弹出 CopyLog 风格的交互式卡片（右上角提供分享与删除两个操作按钮）。
/// @param title 主标题（例如 "已接收同步文件" 或 "已接收文件包"）
/// @param subtitle 副标题（例如 "example.pdf · 2.4 MB"）
/// @param symbolName 左下角文件图标对应的 SF Symbol 名称（例如 "doc.fill" / "folder.fill"）
/// @param durationSeconds 自动收起秒数；<= 0 表示不自动消失，等待用户上滑或点击按钮关闭
/// @param onShare 点击右上角「分享」按钮的回调（已自动收起弹窗）
/// @param onDelete 点击右上角「删除」按钮的回调（已自动收起弹窗）
- (void)showWithTitle:(NSString *)title
             subtitle:(NSString *)subtitle
           symbolName:(NSString *)symbolName
      durationSeconds:(NSTimeInterval)durationSeconds
              onShare:(nullable void (^)(void))onShare
             onDelete:(nullable void (^)(void))onDelete NS_SWIFT_NAME(show(title:subtitle:symbolName:durationSeconds:onShare:onDelete:));

/// 立即动画收起当前顶部弹窗
- (void)dismissAnimated:(BOOL)animated NS_SWIFT_NAME(dismiss(animated:));

@end

NS_ASSUME_NONNULL_END
