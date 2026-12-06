#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SCTBulletinConnectionState) {
    SCTBulletinConnectionStateStopped = 0,
    SCTBulletinConnectionStateConnecting = 1,
    SCTBulletinConnectionStateConnected = 2,
    SCTBulletinConnectionStateUnavailable = 3,
};

@interface SCTBulletinPayload : NSObject
@property (nonatomic, copy) NSString *bulletinID;
@property (nonatomic, copy) NSString *sectionID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, assign) NSTimeInterval timestamp;
@property (nonatomic, assign) BOOL hasExplicitDate;
@end

@interface SCTBulletinMonitor : NSObject

+ (instancetype)sharedMonitor NS_SWIFT_NAME(shared());

@property (nonatomic, assign, readonly) SCTBulletinConnectionState connectionState;
@property (nonatomic, copy, readonly, nullable) NSString *lastErrorMessage;

- (void)startMonitoringWithBulletinHandler:(void (^)(SCTBulletinPayload *payload))bulletinHandler
                              stateHandler:(nullable void (^)(SCTBulletinConnectionState state, NSString * _Nullable detail))stateHandler;

- (void)stopMonitoring;
- (void)reconnectIfNeeded;

@end

NS_ASSUME_NONNULL_END
