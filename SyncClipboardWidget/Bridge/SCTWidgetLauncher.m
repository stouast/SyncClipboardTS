#import "SCTWidgetLauncher.h"
#include <dlfcn.h>
#include <notify.h>
#include <signal.h>
#include <errno.h>

@protocol SCTFBSOpenApplicationOptionsProtocol <NSObject>
+ (instancetype)optionsWithDictionary:(NSDictionary *)dictionary;
@end

@protocol SCTFBSOpenApplicationServiceProtocol <NSObject>
+ (instancetype)serviceWithDefaultShellEndpoint;
- (void)openApplication:(NSString *)bundleID
            withOptions:(id)options
             completion:(void (^)(id _Nullable process, NSError * _Nullable error))completion;
@end

@implementation SCTWidgetLauncher

+ (void)wakeHostAppInBackground:(NSString *)bundleIdentifier
                     completion:(void (^)(BOOL success, NSString * _Nullable errorMsg))completion {
    void *handle = dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_NOW);
    Class svcCls = NSClassFromString(@"FBSOpenApplicationService");
    Class optCls = NSClassFromString(@"FBSOpenApplicationOptions");

    if (!svcCls || !optCls ||
        ![svcCls respondsToSelector:@selector(serviceWithDefaultShellEndpoint)] ||
        ![optCls respondsToSelector:@selector(optionsWithDictionary:)]) {
        if (completion) {
            completion(NO, @"FrontBoardServices 不可用");
        }
        return;
    }

    // 动态读取系统导出键名，若未找到符号则使用标准内部键值回退
    NSString *activateSuspendedKey = @"__ActivateSuspended";
    NSString *activateForEventKey = @"__ActivateForEvent";
    NSString *bgFetchEventKey = @"FBSActivateForEventOptionTypeBackgroundContentFetching";

    if (handle) {
        NSString * __unsafe_unretained *pSuspended = (NSString * __unsafe_unretained *)dlsym(handle, "FBSOpenApplicationOptionKeyActivateSuspended");
        if (pSuspended && *pSuspended) activateSuspendedKey = *pSuspended;

        NSString * __unsafe_unretained *pForEvent = (NSString * __unsafe_unretained *)dlsym(handle, "FBSOpenApplicationOptionKeyActivateForEvent");
        if (pForEvent && *pForEvent) activateForEventKey = *pForEvent;

        NSString * __unsafe_unretained *pBgFetch = (NSString * __unsafe_unretained *)dlsym(handle, "FBSActivateForEventOptionTypeBackgroundContentFetching");
        if (pBgFetch && *pBgFetch) bgFetchEventKey = *pBgFetch;
    }

    NSDictionary *dict = @{
        activateSuspendedKey: @YES,
        activateForEventKey: @{
            bgFetchEventKey: @{}
        }
    };

    id options = [(id<SCTFBSOpenApplicationOptionsProtocol>)optCls optionsWithDictionary:dict];
    id<SCTFBSOpenApplicationServiceProtocol> service = [(id<SCTFBSOpenApplicationServiceProtocol>)svcCls serviceWithDefaultShellEndpoint];

    if (!service) {
        if (completion) {
            completion(NO, @"无法连接 com.apple.frontboard.systemappservices");
        }
        return;
    }

    [service openApplication:bundleIdentifier withOptions:options completion:^(id _Nullable process, NSError * _Nullable error) {
        if (completion) {
            if (error) {
                completion(NO, error.localizedDescription);
            } else {
                completion(YES, nil);
            }
        }
    }];
}

+ (void)postDarwinNotification:(NSString *)name {
    if (name.length > 0) {
        notify_post(name.UTF8String);
    }
}

+ (BOOL)isProcessRunningWithPID:(int32_t)pid {
    if (pid <= 1) return NO;
    int ret = kill((pid_t)pid, 0);
    if (ret == 0) return YES;
    return (errno == EPERM);
}

@end
