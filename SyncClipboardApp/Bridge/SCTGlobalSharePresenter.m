#import "SCTGlobalSharePresenter.h"
#include <objc/runtime.h>
#include <dlfcn.h>
#include <notify.h>
#include <math.h>

@interface UIScreen (SCTGlobalSharePrivate)
- (id)displayConfiguration;
- (CGRect)_referenceBounds;
@end

@interface UIWindow (SCTGlobalShareRotationPrivate)
- (void)_rotateWindowToOrientation:(UIInterfaceOrientation)orientation
                   updateStatusBar:(BOOL)updateStatusBar
                          duration:(double)duration
                     skipCallbacks:(BOOL)skipCallbacks;
- (void)_setRotatableViewOrientation:(UIInterfaceOrientation)orientation
                     updateStatusBar:(BOOL)updateStatusBar
                            duration:(double)duration
                               force:(BOOL)force;
- (void)_setWindowInterfaceOrientation:(UIInterfaceOrientation)orientation;
- (UIInterfaceOrientation)_windowInterfaceOrientation;
- (void)_updateTransformLayer;
@end

@protocol SCTShareRootSceneWindowInitProtocol <NSObject>
- (instancetype)initWithDisplayConfiguration:(id)displayConfig;
@end

@protocol SCTShareFBSOrientationUpdateProtocol <NSObject>
- (UIInterfaceOrientation)orientation;
@end

@protocol SCTShareFBSOrientationObserverProtocol <NSObject>
- (void)setHandler:(void (^)(id<SCTShareFBSOrientationUpdateProtocol> update))handler;
- (void)activeInterfaceOrientationWithCompletion:(void (^)(UIInterfaceOrientation orientation))completion;
- (UIInterfaceOrientation)activeInterfaceOrientation;
- (void)invalidate;
@end

/// 动态注册继承自 UIRootSceneWindow 的全局分享宿主窗口类。
/// 与悬浮呼吸绿点/通知卡片不同，分享菜单弹出期间需要接收触摸与键盘焦点（例如「存储到文件」搜索框）。
static Class SCTGetOrCreateGlobalShareWindowClass(void) {
    static Class shareWinCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class superCls = NSClassFromString(@"UIRootSceneWindow");
        if (!superCls) {
            superCls = [UIWindow class];
        }
        shareWinCls = objc_allocateClassPair(superCls, "SCTGlobalShareWindow", 0);
        if (shareWinCls) {
            SEL secureSel = NSSelectorFromString(@"_shouldCreateContextAsSecure");
            IMP yesIMP = imp_implementationWithBlock(^BOOL(id _self) { return YES; });
            class_addMethod(shareWinCls, secureSel, yesIMP, "B@:");

            SEL statusBarSel = NSSelectorFromString(@"_canAffectStatusBarAppearance");
            IMP noIMP = imp_implementationWithBlock(^BOOL(id _self) { return NO; });
            class_addMethod(shareWinCls, statusBarSel, noIMP, "B@:");

            SEL canBecomeKeySel = NSSelectorFromString(@"_canBecomeKeyWindow");
            class_addMethod(shareWinCls, canBecomeKeySel, yesIMP, "B@:");

            objc_registerClassPair(shareWinCls);
        } else {
            shareWinCls = NSClassFromString(@"SCTGlobalShareWindow") ?: superCls;
        }
    });
    return shareWinCls;
}

@interface SCTGlobalShareRootViewController : UIViewController <UIPopoverPresentationControllerDelegate, UIAdaptivePresentationControllerDelegate>
@property (nonatomic, assign) UIInterfaceOrientation targetOrientation;
@property (nonatomic, copy, nullable) void (^onDismissRequested)(void);
@end

@implementation SCTGlobalShareRootViewController

- (void)loadView {
    UIScreen *screen = [UIScreen mainScreen];
    CGRect bounds = [screen respondsToSelector:@selector(_referenceBounds)] ? [screen _referenceBounds] : screen.bounds;
    if (CGRectIsEmpty(bounds)) {
        bounds = screen.bounds;
    }
    UIView *v = [[UIView alloc] initWithFrame:bounds];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    v.backgroundColor = [UIColor clearColor];
    self.view = v;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UITapGestureRecognizer *fallbackTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleFallbackTap)];
    fallbackTap.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:fallbackTap];
}

- (void)handleFallbackTap {
    if (self.presentedViewController == nil && !self.isBeingPresented && self.onDismissRequested) {
        self.onDismissRequested();
    }
}

- (BOOL)_canShowWhileLocked {
    return NO;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation {
    if (self.targetOrientation == UIInterfaceOrientationPortrait ||
        self.targetOrientation == UIInterfaceOrientationPortraitUpsideDown ||
        self.targetOrientation == UIInterfaceOrientationLandscapeLeft ||
        self.targetOrientation == UIInterfaceOrientationLandscapeRight) {
        return self.targetOrientation;
    }
    return UIInterfaceOrientationPortrait;
}

- (void)popoverPresentationControllerDidDismissPopover:(UIPopoverPresentationController *)popoverPresentationController {
    if (self.onDismissRequested) {
        self.onDismissRequested();
    }
}

- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
    if (self.onDismissRequested) {
        self.onDismissRequested();
    }
}

@end

@interface SCTGlobalSharePresenter () {
    int _lockNotifyToken;
}
@property (nonatomic, strong, nullable) UIWindow *shareWindow;
@property (nonatomic, strong, nullable) SCTGlobalShareRootViewController *shareRootVC;
@property (nonatomic, strong, nullable) id orientationObserver;
@property (nonatomic, assign) UIInterfaceOrientation currentOrientation;
@property (nonatomic, assign) BOOL isScreenLocked;
@property (nonatomic, assign) NSUInteger activeToken;
@property (nonatomic, copy, nullable) void (^completionBlock)(BOOL completed);
@end

@implementation SCTGlobalSharePresenter

+ (instancetype)sharedPresenter {
    static SCTGlobalSharePresenter *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[SCTGlobalSharePresenter alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lockNotifyToken = NOTIFY_TOKEN_INVALID;
        _currentOrientation = UIInterfaceOrientationPortrait;
        [self setupLockStateObserver];
        [self setupSystemOrientationObserver];
        _currentOrientation = [self resolveCurrentOrientation];
    }
    return self;
}

- (void)dealloc {
    if (_lockNotifyToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_lockNotifyToken);
        _lockNotifyToken = NOTIFY_TOKEN_INVALID;
    }
    if ([self.orientationObserver respondsToSelector:@selector(invalidate)]) {
        [self.orientationObserver invalidate];
    }
}

#pragma mark - 锁屏与方向监听

- (void)setupLockStateObserver {
    __weak typeof(self) weakSelf = self;
    notify_register_dispatch("com.apple.springboard.lockstate", &_lockNotifyToken, dispatch_get_main_queue(), ^(int token) {
        uint64_t state = 0;
        notify_get_state(token, &state);
        weakSelf.isScreenLocked = (state != 0);
        if (weakSelf.isScreenLocked) {
            [weakSelf dismissIfNeeded];
        }
    });
    if (_lockNotifyToken != NOTIFY_TOKEN_INVALID) {
        uint64_t initialState = 0;
        if (notify_get_state(_lockNotifyToken, &initialState) == NOTIFY_STATUS_OK) {
            _isScreenLocked = (initialState != 0);
        }
    }
}

- (void)setupSystemOrientationObserver {
    dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_NOW);
    Class obsCls = NSClassFromString(@"FBSOrientationObserver");
    if (!obsCls) return;

    id<SCTShareFBSOrientationObserverProtocol> obs = [[obsCls alloc] init];
    __weak typeof(self) weakSelf = self;
    if ([obs respondsToSelector:@selector(setHandler:)]) {
        [obs setHandler:^(id<SCTShareFBSOrientationUpdateProtocol> update) {
            if (![update respondsToSelector:@selector(orientation)]) return;
            UIInterfaceOrientation ori = [update orientation];
            if (ori == UIInterfaceOrientationUnknown) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;
                if (strongSelf.currentOrientation != ori) {
                    strongSelf.currentOrientation = ori;
                    if (strongSelf.shareWindow) {
                        [strongSelf applyInterfaceOrientation:ori
                                                     toWindow:strongSelf.shareWindow
                                           rootViewController:strongSelf.shareRootVC
                                                     animated:YES];
                    }
                }
            });
        }];
    }
    if ([obs respondsToSelector:@selector(activeInterfaceOrientationWithCompletion:)]) {
        [obs activeInterfaceOrientationWithCompletion:^(UIInterfaceOrientation orientation) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;
                UIInterfaceOrientation sceneOri = [strongSelf activeForegroundSceneOrientation];
                UIInterfaceOrientation target = (sceneOri != UIInterfaceOrientationUnknown) ? sceneOri : orientation;
                if (target != UIInterfaceOrientationUnknown) {
                    strongSelf.currentOrientation = target;
                }
            });
        }];
    }
    self.orientationObserver = obs;
}

- (UIInterfaceOrientation)activeForegroundSceneOrientation {
    if ([UIApplication sharedApplication].applicationState == UIApplicationStateBackground) {
        return UIInterfaceOrientationUnknown;
    }
    if (@available(iOS 13.0, *)) {
        UIInterfaceOrientation anyOri = UIInterfaceOrientationUnknown;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            UIInterfaceOrientation ori = ws.interfaceOrientation;
            if (ori == UIInterfaceOrientationUnknown) continue;
            if (ws.activationState == UISceneActivationStateForegroundActive) {
                return ori;
            }
            if (anyOri == UIInterfaceOrientationUnknown) {
                anyOri = ori;
            }
        }
        return anyOri;
    }
    return UIInterfaceOrientationUnknown;
}

- (UIInterfaceOrientation)resolveCurrentOrientation {
    UIInterfaceOrientation sceneOri = [self activeForegroundSceneOrientation];
    if (sceneOri != UIInterfaceOrientationUnknown) {
        return sceneOri;
    }
    if (self.orientationObserver && [self.orientationObserver respondsToSelector:@selector(activeInterfaceOrientation)]) {
        UIInterfaceOrientation fbsOri = [(id<SCTShareFBSOrientationObserverProtocol>)self.orientationObserver activeInterfaceOrientation];
        if (fbsOri != UIInterfaceOrientationUnknown) {
            return fbsOri;
        }
    }
    if (self.currentOrientation != UIInterfaceOrientationUnknown) {
        return self.currentOrientation;
    }
    return UIInterfaceOrientationPortrait;
}

#pragma mark - 原生窗口旋转与公开展示/关闭接口

- (void)applyInterfaceOrientation:(UIInterfaceOrientation)ori
                         toWindow:(UIWindow *)win
               rootViewController:(nullable SCTGlobalShareRootViewController *)rootVC
                         animated:(BOOL)animated {
    if (!win) return;

    UIInterfaceOrientation validOri = ori;
    if (validOri != UIInterfaceOrientationPortrait &&
        validOri != UIInterfaceOrientationPortraitUpsideDown &&
        validOri != UIInterfaceOrientationLandscapeLeft &&
        validOri != UIInterfaceOrientationLandscapeRight) {
        validOri = UIInterfaceOrientationPortrait;
    }

    rootVC.targetOrientation = validOri;
    double duration = animated ? 0.25 : 0.0;

    void (^applyBlock)(void) = ^{
        if ([win respondsToSelector:@selector(_rotateWindowToOrientation:updateStatusBar:duration:skipCallbacks:)]) {
            [win _rotateWindowToOrientation:validOri updateStatusBar:NO duration:duration skipCallbacks:NO];
        }

        BOOL needsFallback = YES;
        if ([win respondsToSelector:@selector(_windowInterfaceOrientation)]) {
            needsFallback = ([win _windowInterfaceOrientation] != validOri);
        }

        if (needsFallback && [win respondsToSelector:@selector(_setRotatableViewOrientation:updateStatusBar:duration:force:)]) {
            [win _setRotatableViewOrientation:validOri updateStatusBar:NO duration:duration force:YES];
        }

        if ([win respondsToSelector:@selector(_windowInterfaceOrientation)] &&
            [win _windowInterfaceOrientation] != validOri) {
            if ([win respondsToSelector:@selector(_setWindowInterfaceOrientation:)]) {
                [win _setWindowInterfaceOrientation:validOri];
            }
            if ([win respondsToSelector:@selector(_updateTransformLayer)]) {
                [win _updateTransformLayer];
            }
        }

        [win setNeedsLayout];
        [win layoutIfNeeded];
        [rootVC.view setNeedsLayout];
        [rootVC.view layoutIfNeeded];
    };

    if (animated) {
        applyBlock();
    } else {
        [UIView performWithoutAnimation:applyBlock];
    }
}

- (BOOL)presentActivityItems:(NSArray *)items
                  completion:(nullable void (^)(BOOL completed))completion {
    if (!items || items.count == 0) {
        return NO;
    }

    __block BOOL didStart = NO;
    NSArray *itemsCopy = [items copy];

    void (^work)(void) = ^{
        if (self.isScreenLocked) {
            return;
        }

        UIScreen *screen = [UIScreen mainScreen];
        if (!screen) {
            return;
        }

        // 先清理可能尚未结束的旧分享会话
        if (self.activeToken != 0 && (self.shareWindow != nil || self.shareRootVC != nil)) {
            [self cleanupForToken:self.activeToken completed:NO];
        }

        self.activeToken += 1;
        NSUInteger token = self.activeToken;
        self.completionBlock = completion;

        UIInterfaceOrientation ori = [self resolveCurrentOrientation];
        self.currentOrientation = ori;

        Class winCls = SCTGetOrCreateGlobalShareWindowClass();
        CGRect refBounds = [screen respondsToSelector:@selector(_referenceBounds)] ? [screen _referenceBounds] : screen.bounds;
        if (CGRectIsEmpty(refBounds)) {
            refBounds = screen.bounds;
        }

        UIWindow *win = nil;
        if ([winCls instancesRespondToSelector:@selector(initWithDisplayConfiguration:)] &&
            [screen respondsToSelector:@selector(displayConfiguration)]) {
            id displayCfg = [screen displayConfiguration];
            win = [(id<SCTShareRootSceneWindowInitProtocol>)[winCls alloc] initWithDisplayConfiguration:displayCfg];
            win.frame = refBounds;
        } else {
            win = [[winCls alloc] initWithFrame:refBounds];
        }
        if (!win) {
            [self cleanupForToken:token completed:NO];
            return;
        }

        win.backgroundColor = [UIColor clearColor];
        win.opaque = NO;
        win.windowLevel = UIWindowLevelAlert + 50.0;

        SCTGlobalShareRootViewController *rootVC = [[SCTGlobalShareRootViewController alloc] init];
        rootVC.targetOrientation = ori;
        __weak typeof(self) weakSelf = self;
        rootVC.onDismissRequested = ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf cleanupForToken:token completed:NO];
            });
        };

        win.rootViewController = rootVC;
        self.shareWindow = win;
        self.shareRootVC = rootVC;

        [win makeKeyAndVisible];
        [self applyInterfaceOrientation:ori toWindow:win rootViewController:rootVC animated:NO];
        didStart = YES;

        // 在下一轮主线程 RunLoop 弹出分享菜单，确保宿主窗口原生旋转与逻辑尺寸已完全生效
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.activeToken != token) {
                return;
            }
            if (strongSelf.isScreenLocked || !strongSelf.shareRootVC || !strongSelf.shareWindow) {
                [strongSelf cleanupForToken:token completed:NO];
                return;
            }

            UIInterfaceOrientation latestOri = [strongSelf resolveCurrentOrientation];
            strongSelf.currentOrientation = latestOri;
            BOOL orientationMismatch = YES;
            if ([strongSelf.shareWindow respondsToSelector:@selector(_windowInterfaceOrientation)]) {
                orientationMismatch = ([strongSelf.shareWindow _windowInterfaceOrientation] != latestOri);
            }
            if (orientationMismatch) {
                [strongSelf applyInterfaceOrientation:latestOri
                                             toWindow:strongSelf.shareWindow
                                   rootViewController:strongSelf.shareRootVC
                                             animated:NO];
            }

            UIActivityViewController *activityVC = [[UIActivityViewController alloc] initWithActivityItems:itemsCopy applicationActivities:nil];
            activityVC.completionWithItemsHandler = ^(UIActivityType _Nullable activityType, BOOL completed, NSArray * _Nullable returnedItems, NSError * _Nullable activityError) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf cleanupForToken:token completed:completed];
                });
            };
            activityVC.presentationController.delegate = strongSelf.shareRootVC;

            UIPopoverPresentationController *popover = activityVC.popoverPresentationController;
            if (popover) {
                CGRect rootBounds = strongSelf.shareRootVC.view.bounds;
                popover.sourceView = strongSelf.shareRootVC.view;
                CGFloat topY = (latestOri == UIInterfaceOrientationPortrait || latestOri == UIInterfaceOrientationPortraitUpsideDown) ? 92.0 : 54.0;
                popover.sourceRect = CGRectMake(CGRectGetMidX(rootBounds), topY, 1.0, 1.0);
                popover.permittedArrowDirections = UIPopoverArrowDirectionUp;
                popover.delegate = strongSelf.shareRootVC;
            }

            [strongSelf.shareRootVC presentViewController:activityVC animated:YES completion:nil];

            // 0.8s 健康检查兜底：若系统因极端原因未能弹出分享面板，立即销毁透明窗口防止阻塞屏幕触摸
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || s.activeToken != token) return;
                SCTGlobalShareRootViewController *vc = s.shareRootVC;
                if (!vc || (vc.presentedViewController == nil && !vc.isBeingPresented)) {
                    [s cleanupForToken:token completed:NO];
                }
            });
        });
    };

    if ([NSThread isMainThread]) {
        work();
    } else {
        dispatch_sync(dispatch_get_main_queue(), work);
    }

    return didStart;
}

- (void)dismissIfNeeded {
    void (^work)(void) = ^{
        if (self.activeToken != 0 && (self.shareWindow != nil || self.shareRootVC != nil)) {
            [self cleanupForToken:self.activeToken completed:NO];
        }
    };
    if ([NSThread isMainThread]) {
        work();
    } else {
        dispatch_async(dispatch_get_main_queue(), work);
    }
}

- (void)cleanupForToken:(NSUInteger)token completed:(BOOL)completed {
    if (self.activeToken != token) {
        return;
    }
    // 立即递增 token 并取出回调，严格保证幂等
    self.activeToken += 1;
    void (^cb)(BOOL) = [self.completionBlock copy];
    self.completionBlock = nil;

    SCTGlobalShareRootViewController *vc = self.shareRootVC;
    UIWindow *win = self.shareWindow;
    self.shareRootVC = nil;
    self.shareWindow = nil;

    vc.onDismissRequested = nil;
    if (vc.presentedViewController != nil) {
        [vc dismissViewControllerAnimated:NO completion:nil];
    }

    if (win) {
        win.hidden = YES;
        [win resignKeyWindow];
        win.rootViewController = nil;
    }

    if (cb) {
        cb(completed);
    }
}

@end
