#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/IOKitLib.h>
#import <math.h>
#import <time.h>

typedef const void *HIDClient;
typedef const void *HIDService;
typedef const void *HIDEvent;

// IOHID 温度事件尚无公开 API。读取失败时菜单栏显示不可用。
extern HIDClient IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern int IOHIDEventSystemClientSetMatching(HIDClient client, CFDictionaryRef matching);
extern CFArrayRef IOHIDEventSystemClientCopyServices(HIDClient client);
extern CFTypeRef IOHIDServiceClientCopyProperty(HIDService service, CFStringRef key);
extern HIDEvent IOHIDServiceClientCopyEvent(HIDService service, int64_t type, int32_t options, int64_t timestamp);
extern double IOHIDEventGetFloatValue(HIDEvent event, int32_t field);

static NSString *sensorName(id service) {
    return CFBridgingRelease(IOHIDServiceClientCopyProperty((__bridge void *)service, CFSTR("Product")));
}

static BOOL isDieSensor(NSString *name) {
    return [name hasPrefix:@"PMU tdie"] || [name hasPrefix:@"PMU2 tdie"];
}

static NSArray *dieSensors(void) {
    // 传感器引用依赖客户端，客户端随进程退出一起释放。
    static HIDClient client;
    if (!client) {
        client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
        if (!client) return @[];
        NSDictionary *matching = @{@"PrimaryUsagePage": @0xff00, @"PrimaryUsage": @5};
        IOHIDEventSystemClientSetMatching(client, (__bridge CFDictionaryRef)matching);
    }
    NSArray *services = CFBridgingRelease(IOHIDEventSystemClientCopyServices(client));
    NSMutableArray *sensors = [NSMutableArray array];
    for (id service in services) {
        if (isDieSensor(sensorName(service))) [sensors addObject:service];
    }
    return sensors;
}

typedef struct { double peak; double median; NSUInteger hottestIndex; } ChipTemperature;

static double medianTemperature(NSArray<NSNumber *> *values) {
    if (values.count == 0) return NAN;
    NSArray<NSNumber *> *sorted = [values sortedArrayUsingSelector:@selector(compare:)];
    return (sorted[(sorted.count - 1) / 2].doubleValue + sorted[sorted.count / 2].doubleValue) / 2.0;
}

static ChipTemperature readChipTemperature(NSArray *sensors, NSIndexSet **validSensors) {
    const int temperatureEvent = 15;
    NSMutableIndexSet *valid = [NSMutableIndexSet indexSet];
    NSMutableArray<NSNumber *> *values = [NSMutableArray arrayWithCapacity:sensors.count];
    ChipTemperature reading = {.peak = NAN, .median = NAN, .hottestIndex = NSNotFound};
    for (NSUInteger i = 0; i < sensors.count; i++) {
        HIDEvent event = IOHIDServiceClientCopyEvent((__bridge void *)sensors[i], temperatureEvent, 0, 0);
        if (!event) continue;
        double value = IOHIDEventGetFloatValue(event, temperatureEvent << 16);
        CFRelease(event);
        if (isfinite(value) && value > 0 && value < 150) {
            [valid addIndex:i];
            [values addObject:@(value)];
            if (reading.hottestIndex == NSNotFound || value > reading.peak) {
                reading.peak = value;
                reading.hottestIndex = i;
            }
        }
    }
    *validSensors = valid;
    reading.median = medianTemperature(values);
    return reading;
}

typedef struct { double time; double temperature; } Sample;
typedef struct { Sample samples[96]; size_t count; } History;
typedef struct { int window; double increase; } Rise;
static const double alertTriggerTemperature = 90.0;
static const double popupHoldTemperature = 70.0;
static const NSTimeInterval historyRetention = 24 * 60 * 60;

static Rise recordSample(History *history, Sample current) {
    size_t count = history->count;
    if (count && current.time - history->samples[count - 1].time > 2.0) count = 0;

    size_t first = 0;
    while (first < count && current.time - history->samples[first].time > 30.0) first++;
    if (count - first == sizeof(history->samples) / sizeof(Sample)) first++;
    count -= first;
    memmove(history->samples, history->samples + first, count * sizeof(Sample));

    double quickIncrease = 0;
    double slowIncrease = 0;
    for (size_t i = 0; i < count; i++) {
        Sample earlier = history->samples[i];
        double increase = current.temperature - earlier.temperature;
        slowIncrease = fmax(slowIncrease, increase);
        if (current.time - earlier.time <= 2.0) quickIncrease = fmax(quickIncrease, increase);
    }
    history->samples[count] = current;
    history->count = count + 1;
    if (quickIncrease > 10.0) return (Rise){2, quickIncrease};
    if (slowIncrease > 20.0) return (Rise){30, slowIncrease};
    return (Rise){0, 0};
}

static BOOL qualifiesForAlert(Rise rise, double temperature) {
    return rise.window != 0 && temperature > alertTriggerTemperature;
}

static NSArray<NSDictionary *> *recentAlerts(NSArray *entries, NSDate *now) {
    NSDate *cutoff = [now dateByAddingTimeInterval:-historyRetention];
    NSMutableArray *recent = [NSMutableArray array];
    for (id entry in entries) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        NSDate *date = entry[@"date"];
        if ([date isKindOfClass:NSDate.class] && [date compare:cutoff] == NSOrderedDescending
            && [entry[@"window"] isKindOfClass:NSNumber.class]
            && [entry[@"increase"] isKindOfClass:NSNumber.class]
            && [entry[@"temperature"] isKindOfClass:NSNumber.class]) {
            [recent addObject:entry];
        }
    }
    return recent;
}

static BOOL writeAlertHistory(NSArray *entries, NSURL *url, NSError **error) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:entries
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    return data && [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:error]
        && [data writeToURL:url options:NSDataWritingAtomic error:error];
}

static void testDetection(void) {
    assert(isDieSensor(@"PMU tdie19"));
    assert(isDieSensor(@"PMU2 tdie10"));
    assert(!isDieSensor(@"PMU2 tdev1"));
    assert(medianTemperature(@[@92, @50, @52]) == 52);
    assert(medianTemperature(@[@51, @49]) == 50);
    History history = {0};
    assert(recordSample(&history, (Sample){0, 81}).window == 0);
    assert(recordSample(&history, (Sample){2, 91}).window == 0);
    history.count = 0;
    recordSample(&history, (Sample){0, 81});
    assert(recordSample(&history, (Sample){2, 91.1}).window == 2);
    assert(recordSample(&history, (Sample){2.5, 44}).window == 0);
    assert(recordSample(&history, (Sample){110, 80}).window == 0);
    history.count = 0;
    for (int i = 0; i < 30; i++) {
        assert(recordSample(&history, (Sample){i, 72 + 2 * i / 3.0}).window == 0);
    }
    assert(recordSample(&history, (Sample){30, 92}).window == 0);
    assert(recordSample(&history, (Sample){30.5, 93}).window == 30);
    assert(!qualifiesForAlert((Rise){2, 11}, 89.99));
    assert(!qualifiesForAlert((Rise){2, 11}, 90.0));
    assert(qualifiesForAlert((Rise){2, 11}, 90.01));
    assert(qualifiesForAlert((Rise){30, 21}, 90.01));
    assert(!qualifiesForAlert((Rise){0, 0}, 95.0));

    NSDate *now = [NSDate dateWithTimeIntervalSince1970:100000];
    NSDictionary *entry = @{@"date": now, @"window": @2, @"increase": @6.2, @"temperature": @72.0};
    NSMutableDictionary *expired = [entry mutableCopy];
    expired[@"date"] = [now dateByAddingTimeInterval:-historyRetention];
    NSArray *recent = recentAlerts(@[expired, entry], now);
    assert([recent isEqualToArray:@[entry]]);
    NSURL *temporaryFile = [NSFileManager.defaultManager.temporaryDirectory
        URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    assert(writeAlertHistory(recent, temporaryFile, NULL));
    assert([[NSArray arrayWithContentsOfURL:temporaryFile error:NULL] isEqualToArray:recent]);
    [NSFileManager.defaultManager removeItemAtURL:temporaryFile error:NULL];
    puts("两档新升温幅度、90°C 热点门槛和 24 小时历史持久化自检通过");
}

static NSScreen *primaryScreen(void) {
    CGDirectDisplayID mainDisplay = CGMainDisplayID();
    for (NSScreen *screen in NSScreen.screens) {
        if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == mainDisplay) return screen;
    }
    return nil;
}

@interface AcknowledgeButton : NSButton
@end

@implementation AcknowledgeButton
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
@end

@interface HeatMonitor : NSObject <NSApplicationDelegate>
@property NSArray *sensors;
@property NSIndexSet *validSensors;
@property NSStatusItem *statusItem;
@property NSMenuItem *readingItem;
@property NSMenuItem *hotspotItem;
@property NSPanel *popup;
@property NSTimer *popupTimer;
@property NSArray<NSDictionary *> *alerts;
@property NSURL *alertHistoryURL;
@property NSError *alertHistoryError;
@property NSWindow *historyWindow;
@property NSTextView *historyText;
@property BOOL testPopupOnLaunch;
@end

@implementation HeatMonitor {
    History _history;
    double _nextAlert;
    double _nextSensorScan;
    BOOL _automaticPopup;
    BOOL _hotThroughoutPopup;
    BOOL _heatAcknowledged;
    double _lastTemperature;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    if (self.testPopupOnLaunch) {
        _lastTemperature = 72.0;
        [self showPopup:@"Mac 升温提醒测试" detail:@"正在测试高温时手动关闭" automatic:YES];
        NSScreen *screen = self.popup.screen;
        unsigned int display = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        NSRect frame = self.popup.frame;
        NSRect visible = screen.visibleFrame;
        BOOL passed = self.popup.visible && display == CGMainDisplayID()
            && NSContainsRect(visible, frame)
            && fabs(NSMidX(frame) - NSMidX(visible)) <= 1
            && fabs(NSMidY(frame) - NSMidY(visible)) <= 1;
        [self popupTimeout];
        BOOL held = self.popup.visible;
        printf("主屏居中弹窗自检 %s（目标 %u，窗口 %u，%.0f × %.0f pt）\n",
            passed ? "通过" : "失败", CGMainDisplayID(), display, frame.size.width, frame.size.height);
        fflush(stdout);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            NSButton *close = (NSButton *)self.popup.contentView.subviews.lastObject;
            [close performClick:nil];
            BOOL manuallyClosed = !self.popup.visible && self->_heatAcknowledged;
            [self testPopup:nil];
            [self popupTimeout];
            BOOL previewClosed = !self.popup.visible;
            BOOL popupPolicyPassed = held && manuallyClosed && previewClosed;
            printf("持续高温保留、手动关闭和测试提醒收起自检 %s\n", popupPolicyPassed ? "通过" : "失败");
            exit(passed && popupPolicyPassed ? 0 : 1);
        });
        return;
    }

    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    self.alertHistoryURL = [[support URLByAppendingPathComponent:@"Mac 升温提醒" isDirectory:YES]
        URLByAppendingPathComponent:@"触发记录.plist"];
    NSError *error = nil;
    self.alerts = [NSArray arrayWithContentsOfURL:self.alertHistoryURL error:&error] ?: @[];
    if (error && !([error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError)) {
        self.alertHistoryError = error;
    }
    [self removeExpiredAlerts];
    NSTimer *expiryTimer = [NSTimer timerWithTimeInterval:60 repeats:YES block:^(NSTimer *timer) {
        [self removeExpiredAlerts];
    }];
    [NSRunLoop.mainRunLoop addTimer:expiryTimer forMode:NSRunLoopCommonModes];

    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.image = [NSImage imageWithSystemSymbolName:@"thermometer.medium" accessibilityDescription:@"芯片温度"];
    self.statusItem.button.imagePosition = NSImageLeft;
    self.statusItem.button.toolTip = @"芯片温度中位数 · 点击查看热点温度";
    NSMenu *menu = [[NSMenu alloc] init];
    self.readingItem = [menu addItemWithTitle:@"正在读取芯片温度…" action:nil keyEquivalent:@""];
    self.hotspotItem = [menu addItemWithTitle:@"正在读取芯片热点…" action:nil keyEquivalent:@""];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"最近 24 小时触发记录" action:@selector(openHistory:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"测试主屏提醒" action:@selector(testPopup:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"退出升温提醒" action:@selector(terminate:) keyEquivalent:@"q"].target = NSApp;
    self.statusItem.menu = menu;

    [self sample];
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
        [self sample];
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}

- (void)sample {
    double now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9;
    if (self.validSensors.count == 0 && now >= _nextSensorScan) {
        self.sensors = dieSensors();
        _nextSensorScan = now + 10.0;
    }
    NSIndexSet *validSensors = nil;
    ChipTemperature reading = readChipTemperature(self.sensors, &validSensors);
    double temperature = reading.peak;
    if (![self.validSensors isEqualToIndexSet:validSensors]) _history.count = 0;
    self.validSensors = validSensors;
    _lastTemperature = temperature;
    if (!isfinite(temperature)) {
        self.statusItem.button.title = @"—";
        self.readingItem.title = @"暂时读不到芯片温度";
        self.hotspotItem.hidden = YES;
        return;
    }
    if (temperature < popupHoldTemperature) {
        _hotThroughoutPopup = NO;
        _heatAcknowledged = NO;
    }

    NSString *title = [NSString stringWithFormat:@"%.0f°C", reading.median];
    if (![self.statusItem.button.title isEqualToString:title]) self.statusItem.button.title = title;
    self.readingItem.title = [NSString stringWithFormat:@"芯片温度中位数 %.1f°C · %lu 个探头",
        reading.median, (unsigned long)validSensors.count];
    self.hotspotItem.title = [NSString stringWithFormat:@"芯片热点 %.1f°C", temperature];
    self.hotspotItem.hidden = NO;
    Rise rise = recordSample(&_history, (Sample){now, temperature});
    if (qualifiesForAlert(rise, temperature) && now >= _nextAlert && !_heatAcknowledged
        && !(_automaticPopup && self.popup.visible)) {
        NSString *detail = [NSString stringWithFormat:@"%d 秒内升高 %.1f°C，当前热点 %.1f°C",
            rise.window, rise.increase, temperature];
        if ([self showPopup:@"Mac 芯片热点快速升温" detail:detail automatic:YES]) {
            _nextAlert = now + 60.0;
            NSDate *date = NSDate.date;
            self.alerts = [recentAlerts(self.alerts, date) arrayByAddingObject:@{
                @"date": date, @"window": @(rise.window), @"increase": @(rise.increase),
                @"temperature": @(temperature), @"median": @(reading.median),
                @"sensor": sensorName(self.sensors[reading.hottestIndex]) ?: @""
            }];
            [self saveAlerts];
        }
    }
}

- (void)removeExpiredAlerts {
    NSArray *recent = recentAlerts(self.alerts, NSDate.date);
    if (recent.count == self.alerts.count) return;
    self.alerts = recent;
    [self saveAlerts];
}

- (void)saveAlerts {
    NSError *error = nil;
    writeAlertHistory(self.alerts, self.alertHistoryURL, &error);
    self.alertHistoryError = error;
    [self renderHistory];
}

- (void)renderHistory {
    if (!self.historyText) return;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (self.alertHistoryError) [lines addObject:@"触发记录文件暂时无法读取或保存。"];
    for (NSDictionary *entry in self.alerts.reverseObjectEnumerator) {
        NSString *time = [NSDateFormatter localizedStringFromDate:entry[@"date"]
            dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterMediumStyle];
        double peak = [entry[@"temperature"] doubleValue];
        double rise = [entry[@"increase"] doubleValue];
        NSString *line = [NSString stringWithFormat:@"%@    %d 秒内 +%.1f°C    %.1f°C → %.1f°C",
            time, [entry[@"window"] intValue], rise, peak - rise, peak];
        NSNumber *median = entry[@"median"];
        NSString *sensor = entry[@"sensor"];
        if ([median isKindOfClass:NSNumber.class] && [sensor isKindOfClass:NSString.class]) {
            line = [line stringByAppendingFormat:@"\n芯片中位温度 %.1f°C    热点探头 %@",
                median.doubleValue, sensor];
        }
        [lines addObject:line];
    }
    self.historyText.string = lines.count ? [lines componentsJoinedByString:@"\n\n"] : @"最近 24 小时暂无触发记录。";
}

- (void)openHistory:(id)sender {
    [self removeExpiredAlerts];
    if (!self.historyWindow) {
        NSRect frame = NSMakeRect(0, 0, 640, 340);
        self.historyWindow = [[NSWindow alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
            backing:NSBackingStoreBuffered defer:NO];
        self.historyWindow.releasedWhenClosed = NO;
        self.historyWindow.title = @"最近 24 小时触发记录";
        NSScrollView *scroll = [NSTextView scrollableTextView];
        self.historyText = (NSTextView *)scroll.documentView;
        self.historyText.editable = NO;
        self.historyText.font = [NSFont monospacedSystemFontOfSize:15 weight:NSFontWeightRegular];
        self.historyText.textContainerInset = NSMakeSize(20, 20);
        self.historyWindow.contentView = scroll;
        [self.historyWindow center];
    }
    [self renderHistory];
    [NSApp activate];
    [self.historyWindow makeKeyAndOrderFront:nil];
}

- (void)testPopup:(id)sender {
    if (_automaticPopup && self.popup.visible) return;
    [self showPopup:@"Mac 升温提醒测试" detail:@"主屏幕弹窗测试" automatic:NO];
}

- (void)popupTimeout {
    if (!_hotThroughoutPopup) [self dismissPopup:nil];
}

- (void)dismissPopup:(id)sender {
    if (sender && _automaticPopup && _lastTemperature >= popupHoldTemperature) _heatAcknowledged = YES;
    [self.popupTimer invalidate];
    self.popupTimer = nil;
    [self.popup orderOut:nil];
    self.popup = nil;
    _automaticPopup = NO;
    _hotThroughoutPopup = NO;
}

- (BOOL)showPopup:(NSString *)title detail:(NSString *)detail automatic:(BOOL)automatic {
    NSScreen *screen = primaryScreen();
    if (!screen) return NO;
    [self.popupTimer invalidate];
    [self.popup orderOut:nil];

    NSRect visible = screen.visibleFrame;
    CGFloat width = MIN(680, NSWidth(visible) - 32);
    const CGFloat height = 288;
    NSRect frame = NSMakeRect(NSMidX(visible) - width / 2, NSMidY(visible) - height / 2, width, height);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO screen:screen];
    panel.level = NSFloatingWindowLevel;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    panel.hidesOnDeactivate = NO;
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = YES;
    panel.accessibilityLabel = title;

    NSColor *accent = [NSColor colorWithSRGBRed:1 green:0.61 blue:0.24 alpha:1];
    NSView *background = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    background.wantsLayer = YES;
    background.layer.backgroundColor = [NSColor colorWithSRGBRed:0.15 green:0.08 blue:0.05 alpha:1].CGColor;
    background.layer.borderColor = accent.CGColor;
    background.layer.borderWidth = 3;
    background.layer.cornerRadius = 24;
    background.layer.masksToBounds = YES;
    panel.contentView = background;

    NSImage *symbol = [NSImage imageWithSystemSymbolName:@"exclamationmark.triangle.fill" accessibilityDescription:nil];
    NSImageView *icon = [NSImageView imageViewWithImage:symbol];
    icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:52 weight:NSFontWeightSemibold];
    icon.contentTintColor = accent;
    icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    icon.frame = NSMakeRect((width - 68) / 2, 193, 68, 62);
    [background addSubview:icon];

    NSTextField *heading = [NSTextField labelWithString:title];
    heading.font = [NSFont boldSystemFontOfSize:36];
    heading.textColor = NSColor.whiteColor;
    heading.alignment = NSTextAlignmentCenter;
    heading.frame = NSMakeRect(24, 136, width - 48, 48);
    [background addSubview:heading];
    NSTextField *body = [NSTextField labelWithString:detail];
    body.font = [NSFont systemFontOfSize:22 weight:NSFontWeightMedium];
    body.textColor = [NSColor colorWithSRGBRed:1 green:0.88 blue:0.75 alpha:1];
    body.alignment = NSTextAlignmentCenter;
    body.frame = NSMakeRect(24, 93, width - 48, 30);
    [background addSubview:body];

    NSButton *close = [[AcknowledgeButton alloc] initWithFrame:NSMakeRect((width - 116) / 2, 30, 116, 40)];
    close.title = @"关闭";
    close.bezelStyle = NSBezelStyleRounded;
    close.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    close.font = [NSFont systemFontOfSize:18 weight:NSFontWeightSemibold];
    close.target = self;
    close.action = @selector(dismissPopup:);
    [background addSubview:close];

    _automaticPopup = automatic;
    _hotThroughoutPopup = automatic;
    self.popup = panel;
    [panel setFrame:frame display:YES];
    [panel orderFrontRegardless];
    self.popupTimer = [NSTimer timerWithTimeInterval:10 repeats:NO block:^(NSTimer *timer) {
        [self popupTimeout];
    }];
    [NSRunLoop.mainRunLoop addTimer:self.popupTimer forMode:NSRunLoopCommonModes];
    return panel.visible;
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "--self-test") == 0) {
            testDetection();
            return 0;
        }
        if (argc == 2 && strcmp(argv[1], "--sensors") == 0) {
            NSArray *sensors = dieSensors();
            NSIndexSet *valid = nil;
            ChipTemperature reading = readChipTemperature(sensors, &valid);
            if (!valid.count) {
                fprintf(stderr, "读不到芯片温度（发现 %lu 个探针）\n", (unsigned long)sensors.count);
                return 1;
            }
            printf("%lu/%lu 个芯片探头有效，中位 %.1f°C，热点 %.1f°C（%s），macOS 热状态 %ld\n",
                (unsigned long)valid.count, (unsigned long)sensors.count,
                reading.median, reading.peak, sensorName(sensors[reading.hottestIndex]).UTF8String,
                (long)NSProcessInfo.processInfo.thermalState);
            return 0;
        }
        HeatMonitor *monitor = [[HeatMonitor alloc] init];
        monitor.testPopupOnLaunch = argc == 2 && strcmp(argv[1], "--test-popup") == 0;
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyAccessory;
        app.delegate = monitor;
        [app run];
        return 0;
    }
}
