#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCTOverlayIndicator : NSObject

+ (instancetype)sharedIndicator NS_SWIFT_NAME(shared());

/// 实时应用全局左下角呼吸小绿点配置（立即生效，支持 iPad 横竖屏自动定位与触摸 100% 穿透）
- (void)applyEnabled:(BOOL)enabled
   followOrientation:(BOOL)followOrientation
             offsetX:(CGFloat)offsetX
             offsetY:(CGFloat)offsetY
            diameter:(CGFloat)diameter
          maxOpacity:(CGFloat)maxOpacity
      hideWhenLocked:(BOOL)hideWhenLocked
    NS_SWIFT_NAME(applyEnabled(_:followOrientation:offsetX:offsetY:diameter:maxOpacity:hideWhenLocked:));

/// 设置是否处于异常告警态（正常为翠绿色呼吸，异常为琥珀橙呼吸）
- (void)setWarningState:(BOOL)isWarning NS_SWIFT_NAME(setWarningState(_:));

/// 触发一次轻柔的同步完成脉冲闪烁
- (void)pulseSyncFlash NS_SWIFT_NAME(pulseSyncFlash());

/// 主动同步当前屏幕方向并刷新悬浮圆点位置（供前后台切换与场景旋转回调调用）
- (void)refreshOrientation NS_SWIFT_NAME(refreshOrientation());

@end

NS_ASSUME_NONNULL_END
