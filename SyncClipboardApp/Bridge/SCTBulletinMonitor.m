#import "SCTBulletinMonitor.h"
#include <dlfcn.h>

@protocol SCTBBObserverProtocol <NSObject>
@optional
- (instancetype)initWithQueue:(dispatch_queue_t)queue calloutQueue:(dispatch_queue_t)calloutQueue;
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
- (void)setDelegate:(id)delegate;
- (void)setObserverFeed:(NSUInteger)feed;
- (void)invalidate;
@end

@protocol SCTBBContentProtocol <NSObject>
@optional
- (NSString *)title;
- (NSString *)subtitle;
- (NSString *)message;
@end

@protocol SCTBBBulletinProtocol <NSObject>
@optional
- (NSString *)bulletinID;
- (NSString *)recordID;
- (NSString *)sectionID;
- (NSString *)title;
- (NSString *)subtitle;
- (NSString *)message;
- (id<SCTBBContentProtocol>)content;
- (NSDate *)date;
- (NSDate *)recencyDate;
- (NSDate *)publicationDate;
@end

@implementation SCTBulletinPayload
@end

@interface SCTBulletinMonitor ()
@property (nonatomic, strong) dispatch_queue_t observerQueue;
@property (nonatomic, strong, nullable) id observer;
@property (nonatomic, assign) BOOL shouldMonitor;
@property (nonatomic, assign) NSUInteger monitorGeneration;
@property (nonatomic, assign) NSTimeInterval connectedOrStartedTimestamp;
@property (nonatomic, assign, readwrite) SCTBulletinConnectionState connectionState;
@property (nonatomic, copy, readwrite, nullable) NSString *lastErrorMessage;
@property (nonatomic, copy, nullable) void (^bulletinHandler)(SCTBulletinPayload *payload);
@property (nonatomic, copy, nullable) void (^stateHandler)(SCTBulletinConnectionState state, NSString * _Nullable detail);
@end

@implementation SCTBulletinMonitor

+ (instancetype)sharedMonitor {
    static SCTBulletinMonitor *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[SCTBulletinMonitor alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _observerQueue = dispatch_queue_create("com.troll.syncclipboard.bbobserver", DISPATCH_QUEUE_SERIAL);
        _connectionState = SCTBulletinConnectionStateStopped;
    }
    return self;
}

- (void)startMonitoringWithBulletinHandler:(void (^)(SCTBulletinPayload * _Nonnull))bulletinHandler
                              stateHandler:(void (^)(SCTBulletinConnectionState, NSString * _Nullable))stateHandler {
    dispatch_async(self.observerQueue, ^{
        self.bulletinHandler = bulletinHandler;
        self.stateHandler = stateHandler;

        if (self.shouldMonitor && self.observer != nil && self.connectionState != SCTBulletinConnectionStateUnavailable) {
            [self emitCurrentStateOnMainQueue];
            return;
        }

        self.shouldMonitor = YES;
        self.monitorGeneration += 1;
        [self setupObserverOnQueueWithGeneration:self.monitorGeneration];
    });
}

- (void)stopMonitoring {
    dispatch_async(self.observerQueue, ^{
        self.shouldMonitor = NO;
        self.monitorGeneration += 1;
        [self teardownObserverOnQueue];
        self.bulletinHandler = nil;
        [self updateStateOnQueue:SCTBulletinConnectionStateStopped errorMessage:nil detail:@"未开启"];
    });
}

- (void)reconnectIfNeeded {
    dispatch_async(self.observerQueue, ^{
        if (!self.shouldMonitor) return;
        self.monitorGeneration += 1;
        [self setupObserverOnQueueWithGeneration:self.monitorGeneration];
    });
}

#pragma mark - 内部连接生命周期（仅在 observerQueue 内调用）

- (void)teardownObserverOnQueue {
    id existing = self.observer;
    self.observer = nil;
    if (existing) {
        if ([existing respondsToSelector:@selector(setDelegate:)]) {
            [(id<SCTBBObserverProtocol>)existing setDelegate:nil];
        }
        if ([existing respondsToSelector:@selector(invalidate)]) {
            [(id<SCTBBObserverProtocol>)existing invalidate];
        }
    }
}

- (void)setupObserverOnQueueWithGeneration:(NSUInteger)generation {
    if (!self.shouldMonitor || generation != self.monitorGeneration) return;

    [self teardownObserverOnQueue];

    void *handle = dlopen("/System/Library/PrivateFrameworks/BulletinBoard.framework/BulletinBoard", RTLD_NOW);
    Class observerCls = NSClassFromString(@"BBObserver");
    if (!handle || !observerCls) {
        NSString *err = @"无法加载 BulletinBoard.framework 或 BBObserver 类";
        [self updateStateOnQueue:SCTBulletinConnectionStateUnavailable errorMessage:err detail:err];
        return;
    }

    id observer = nil;
    id allocated = [observerCls alloc];
    if ([observerCls instancesRespondToSelector:@selector(initWithQueue:calloutQueue:)]) {
        observer = [(id<SCTBBObserverProtocol>)allocated initWithQueue:self.observerQueue calloutQueue:self.observerQueue];
    } else if ([observerCls instancesRespondToSelector:@selector(initWithQueue:)]) {
        observer = [(id<SCTBBObserverProtocol>)allocated initWithQueue:self.observerQueue];
    } else {
        observer = [allocated init];
    }

    if (!observer) {
        NSString *err = @"BBObserver 初始化失败（可能缺少 com.apple.bulletinboard.observer 权限）";
        [self updateStateOnQueue:SCTBulletinConnectionStateUnavailable errorMessage:err detail:err];
        return;
    }

    self.observer = observer;
    self.connectedOrStartedTimestamp = [[NSDate date] timeIntervalSince1970];

    if ([observer respondsToSelector:@selector(setDelegate:)]) {
        [(id<SCTBBObserverProtocol>)observer setDelegate:self];
    }
    if ([observer respondsToSelector:@selector(setObserverFeed:)]) {
        [(id<SCTBBObserverProtocol>)observer setObserverFeed:(NSUInteger)0xFFFF];
    }

    [self updateStateOnQueue:SCTBulletinConnectionStateConnecting errorMessage:nil detail:@"正在连接 BulletinBoard 服务…"];
}

- (void)scheduleReconnectWithGeneration:(NSUInteger)generation {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), self.observerQueue, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.shouldMonitor || strongSelf.monitorGeneration != generation) {
            return;
        }
        strongSelf.monitorGeneration += 1;
        [strongSelf setupObserverOnQueueWithGeneration:strongSelf.monitorGeneration];
    });
}

- (void)updateStateOnQueue:(SCTBulletinConnectionState)state
              errorMessage:(nullable NSString *)errorMessage
                    detail:(nullable NSString *)detail {
    self.connectionState = state;
    self.lastErrorMessage = errorMessage;
    void (^handler)(SCTBulletinConnectionState, NSString * _Nullable) = self.stateHandler;
    if (!handler) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        handler(state, detail);
    });
}

- (void)emitCurrentStateOnMainQueue {
    SCTBulletinConnectionState state = self.connectionState;
    NSString *detail = self.lastErrorMessage;
    if (!detail) {
        switch (state) {
            case SCTBulletinConnectionStateConnected:
                detail = @"已连接系统通知流";
                break;
            case SCTBulletinConnectionStateConnecting:
                detail = @"正在连接 BulletinBoard 服务…";
                break;
            case SCTBulletinConnectionStateUnavailable:
                detail = @"通知通道不可用";
                break;
            case SCTBulletinConnectionStateStopped:
            default:
                detail = @"未开启";
                break;
        }
    }
    void (^handler)(SCTBulletinConnectionState, NSString * _Nullable) = self.stateHandler;
    if (!handler) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        handler(state, detail);
    });
}

#pragma mark - BBObserverDelegate

- (void)observer:(id)observer noteServerConnectionStateChanged:(BOOL)connected {
    if (!self.shouldMonitor || observer != self.observer) return;

    if (connected) {
        self.connectedOrStartedTimestamp = [[NSDate date] timeIntervalSince1970];
        [self updateStateOnQueue:SCTBulletinConnectionStateConnected errorMessage:nil detail:@"已连接系统通知流"];
    } else {
        [self updateStateOnQueue:SCTBulletinConnectionStateConnecting errorMessage:nil detail:@"通知服务断开，3 秒后重连…"];
        [self scheduleReconnectWithGeneration:self.monitorGeneration];
    }
}

- (void)observer:(id)observer addBulletin:(id)bulletin forFeed:(NSUInteger)feed {
    [self processIncomingBulletin:bulletin fromObserver:observer];
}

- (void)observer:(id)observer
     addBulletin:(id)bulletin
         forFeed:(NSUInteger)feed
playLightsAndSirens:(BOOL)playLightsAndSirens
       withReply:(void (^)(BOOL))reply {
    if (reply) {
        reply(YES);
    }
    [self processIncomingBulletin:bulletin fromObserver:observer];
}

- (void)observer:(id)observer modifyBulletin:(id)bulletin forFeed:(NSUInteger)feed {
    [self processIncomingBulletin:bulletin fromObserver:observer];
}

#pragma mark - BBBulletin 字段解析与过期存量过滤

- (void)processIncomingBulletin:(id)bulletin fromObserver:(id)observer {
    if (!self.shouldMonitor || observer != self.observer || !bulletin) return;

    id<SCTBBBulletinProtocol> bb = (id<SCTBBBulletinProtocol>)bulletin;

    NSString *sectionID = ([bb respondsToSelector:@selector(sectionID)] ? [bb sectionID] : nil) ?: @"";
    NSString *bulletinID = ([bb respondsToSelector:@selector(bulletinID)] ? [bb bulletinID] : nil);
    if (bulletinID.length == 0 && [bb respondsToSelector:@selector(recordID)]) {
        bulletinID = [bb recordID];
    }
    bulletinID = bulletinID ?: @"";

    NSString *title = ([bb respondsToSelector:@selector(title)] ? [bb title] : nil) ?: @"";
    NSString *subtitle = ([bb respondsToSelector:@selector(subtitle)] ? [bb subtitle] : nil) ?: @"";
    NSString *message = ([bb respondsToSelector:@selector(message)] ? [bb message] : nil) ?: @"";

    if (message.length == 0 && [bb respondsToSelector:@selector(content)]) {
        id<SCTBBContentProtocol> content = [bb content];
        if (content) {
            if (message.length == 0 && [content respondsToSelector:@selector(message)]) {
                message = [content message] ?: @"";
            }
            if (title.length == 0 && [content respondsToSelector:@selector(title)]) {
                title = [content title] ?: @"";
            }
            if (subtitle.length == 0 && [content respondsToSelector:@selector(subtitle)]) {
                subtitle = [content subtitle] ?: @"";
            }
        }
    }

    if (title.length == 0 && subtitle.length == 0 && message.length == 0) {
        return;
    }

    NSDate *bulletinDate = nil;
    if ([bb respondsToSelector:@selector(date)]) {
        bulletinDate = [bb date];
    }
    if (!bulletinDate && [bb respondsToSelector:@selector(recencyDate)]) {
        bulletinDate = [bb recencyDate];
    }
    if (!bulletinDate && [bb respondsToSelector:@selector(publicationDate)]) {
        bulletinDate = [bb publicationDate];
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    BOOL hasExplicitDate = (bulletinDate != nil);
    NSTimeInterval ts = hasExplicitDate ? [bulletinDate timeIntervalSince1970] : now;

    if (hasExplicitDate) {
        if (now - self.connectedOrStartedTimestamp < 2.0 && now - ts > 30.0) {
            return;
        }
        if (now - ts > 120.0) {
            return;
        }
    }

    SCTBulletinPayload *payload = [[SCTBulletinPayload alloc] init];
    payload.bulletinID = bulletinID;
    payload.sectionID = sectionID;
    payload.title = title;
    payload.subtitle = subtitle;
    payload.message = message;
    payload.timestamp = ts;
    payload.hasExplicitDate = hasExplicitDate;

    void (^handler)(SCTBulletinPayload *) = self.bulletinHandler;
    if (!handler) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        handler(payload);
    });
}

@end
