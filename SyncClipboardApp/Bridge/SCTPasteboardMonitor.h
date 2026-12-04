#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SCTClipboardItemKind) {
    SCTClipboardItemKindEmpty = 0,
    SCTClipboardItemKindText = 1,
    SCTClipboardItemKindImage = 2,
    SCTClipboardItemKindFile = 3,
};

@interface SCTClipboardPayload : NSObject
@property (nonatomic, assign) SCTClipboardItemKind kind;
@property (nonatomic, copy, nullable) NSString *text;
@property (nonatomic, strong, nullable) NSData *pngData;
@property (nonatomic, copy, nullable) NSString *imageFileExtension;
@property (nonatomic, copy, nullable) NSArray<NSURL *> *fileURLs;
@property (nonatomic, assign) NSInteger changeCount;
@end

typedef void (^SCTPasteboardChangeHandler)(SCTClipboardPayload *payload);

@interface SCTPasteboardMonitor : NSObject

+ (instancetype)sharedMonitor NS_SWIFT_NAME(shared());

/// 启动系统剪贴板静默监听（基于 Darwin 通知 com.apple.pasteboard.notify.changed + 轻量级 changeCount 巡检）
- (void)startMonitoringWithHandler:(SCTPasteboardChangeHandler)handler NS_SWIFT_NAME(startMonitoring(_:));

/// 停止监听
- (void)stopMonitoring NS_SWIFT_NAME(stopMonitoring());

/// 立即静默读取当前系统剪贴板内容（配合 background-access & paste-unchecked 巨魔权限）
- (SCTClipboardPayload *)readCurrentPayload NS_SWIFT_NAME(readCurrentPayload());

/// 静默将纯文本写入系统剪贴板，并自动标记 changeCount 防止回环触发上传
- (BOOL)writeTextSilently:(NSString *)text NS_SWIFT_NAME(writeTextSilently(_:));

/// 静默将图片数据写入系统剪贴板，并自动标记 changeCount 防止回环触发上传
- (BOOL)writeImageDataSilently:(NSData *)imageData NS_SWIFT_NAME(writeImageDataSilently(_:));

@end

NS_ASSUME_NONNULL_END
