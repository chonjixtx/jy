// SpringBoardService.xm —— 注入 SpringBoard：
// 1) 悬浮球 + 面板 + 准星
// 2) GameController 抓外接键鼠（GCKeyboard / GCMouse，公开 API）
// 3) 键位映射引擎：把按键动作翻译成触摸指令，经 CFMessagePort 发给 backboardd
// 4) 触点编辑器：面板上拖拽调整每个映射点

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <GameController/GameController.h>
#import <QuartzCore/QuartzCore.h>
#import <spawn.h>
#import "JYCommon.h"

extern char **environ;

#pragma mark - 触摸发送端

@interface JYTouchClient : NSObject
+ (instancetype)shared;
- (void)send:(int32_t)cmd finger:(int32_t)finger point:(CGPoint)p;
@end

@implementation JYTouchClient {
    CFMessagePortRef _port;
    int32_t _nextFinger;
}

+ (instancetype)shared {
    static JYTouchClient *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [JYTouchClient new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _port = CFMessagePortCreateRemote(kCFAllocatorDefault, (__bridge CFStringRef)JY_PORT_NAME);
        _nextFinger = 1;
    }
    return self;
}

- (void)send:(int32_t)cmd finger:(int32_t)finger point:(CGPoint)p {
    if (!_port) {
        _port = CFMessagePortCreateRemote(kCFAllocatorDefault, (__bridge CFStringRef)JY_PORT_NAME);
        if (!_port) return;
    }
    JYTouchMsg m = { cmd, finger, (float)p.x, (float)p.y };
    CFDataRef d = CFDataCreate(kCFAllocatorDefault, (const UInt8 *)&m, sizeof(m));
    CFMessagePortSendRequest(_port, 0, d, 0.02, 0.02, NULL, NULL);
    CFRelease(d);
}

- (int32_t)allocFinger { return (_nextFinger = (_nextFinger % 9) + 1); }
@end

#pragma mark - 配置

@interface JYConfig : NSObject
@property (nonatomic, strong) NSMutableDictionary *root;
+ (instancetype)shared;
- (void)load;
- (void)save;
- (NSMutableArray *)keymaps;
- (NSMutableDictionary *)activeKeymap;
- (NSMutableArray *)components;
@end

@implementation JYConfig

+ (instancetype)shared {
    static JYConfig *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [JYConfig new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) { [self load]; }
    return self;
}

- (void)load {
    [[NSFileManager defaultManager] createDirectoryAtPath:JY_CONFIG_DIR
                              withIntermediateDirectories:YES attributes:nil error:NULL];
    NSData *d = [NSData dataWithContentsOfFile:JY_CONFIG_PATH];
    id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:NULL] : nil;
    if ([obj isKindOfClass:[NSMutableDictionary class]]) {
        _root = obj;
    } else {
        _root = [[self defaultConfig] mutableCopy];
        [self save];
    }
    if (!_root[@"keymaps"]) _root[@"keymaps"] = [NSMutableArray array];
    if (!_root[@"active"]) _root[@"active"] = @0;
}

- (void)save {
    NSData *d = [NSJSONSerialization dataWithJSONObject:_root
                                                options:NSJSONWritingPrettyPrinted error:NULL];
    [d writeToFile:JY_CONFIG_PATH atomically:YES];
}

- (NSDictionary *)defaultConfig {
    return @{
        @"version": @2,
        @"enabled": @YES,
        @"crosshair": @NO,
        @"active": @0,
        @"keymaps": @[
            @{
                @"name": @"默认方案（和平精英）",
                @"bundle": @"com.tencent.tmgp.pubgmhd",
                @"components": @[
                    @{ @"type": @"joystick", @"name": @"移动", @"x": @0.13, @"y": @0.78, @"radius": @0.10,
                       @"keys": @{ @"up": @26, @"down": @22, @"left": @4, @"right": @7 } },      // W S A D
                    @{ @"type": @"touch", @"name": @"开火", @"x": @0.90, @"y": @0.80, @"key": @44 },  // Space
                    @{ @"type": @"touch", @"name": @"开镜", @"x": @0.82, @"y": @0.62, @"key": @224 }, // 左 Ctrl
                    @{ @"type": @"touch", @"name": @"跳跃", @"x": @0.93, @"y": @0.62, @"key": @225 },
                    @{ @"type": @"look",  @"name": @"视角", @"x": @0.60, @"y": @0.45, @"sensitivity": @2.4 },
                    @{ @"type": @"macro", @"name": @"换弹", @"key": @21, @"steps": @[
                          @{ @"x": @0.90, @"y": @0.80, @"delay": @0.05 },
                          @{ @"x": @0.90, @"y": @0.80, @"delay": @1.40 } ] }   // R
                ]
            }
        ]
    };
}

- (NSMutableArray *)keymaps { return _root[@"keymaps"]; }

- (NSMutableDictionary *)activeKeymap {
    NSInteger idx = [_root[@"active"] integerValue];
    NSArray *m = [self keymaps];
    if (idx < 0 || idx >= (NSInteger)m.count) return m.count ? m[0] : nil;
    return m[idx];
}

- (NSMutableArray *)components { return [self activeKeymap][@"components"]; }
@end

#pragma mark - 映射引擎

@interface JYEngine : NSObject
+ (instancetype)shared;
- (void)start;
- (void)setEditing:(BOOL)editing;
- (void)toggleEnabled;
@end

@implementation JYEngine {
    UIWindow *_ballWindow;
    UIButton *_ball;
    UIWindow *_crosshairWindow;
    UIView *_crosshair;
    UIWindow *_editorWindow;
    UIView *_editorRoot;

    NSTimer *_tick;
    NSTimer *_macroTimer;

    // 输入状态
    NSMutableSet *_pressedKeys;
    NSMutableDictionary *_joystickDirs;   // 组件索引 -> 方向集合
    NSMutableDictionary *_heldTouch;      // 组件索引 -> finger
    NSMutableSet *_activeFingers;

    // 鼠标视角
    BOOL _lookActive;
    CGPoint _lookAnchor;
    CGPoint _lookOffset;
    int32_t _lookFinger;
}

+ (instancetype)shared {
    static JYEngine *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [JYEngine new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _pressedKeys = [NSMutableSet set];
        _joystickDirs = [NSMutableDictionary dictionary];
        _heldTouch = [NSMutableDictionary dictionary];
        _activeFingers = [NSMutableSet set];
    }
    return self;
}

- (void)start {
    [self buildBall];
    [self buildCrosshair];
    [self captureInput];
    _tick = [NSTimer scheduledTimerWithTimeInterval:1.0 / 60.0 target:self
                                           selector:@selector(tick) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_tick forMode:NSRunLoopCommonModes];
}

#pragma mark 界面

- (UIWindow *)makeWindowAt:(CGFloat)level {
    UIWindow *w = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    w.windowLevel = level;
    w.backgroundColor = [UIColor clearColor];
    w.rootViewController = [UIViewController new];
    w.hidden = NO;
    return w;
}

- (void)buildBall {
    _ballWindow = [self makeWindowAt:JY_WINDOW_LEVEL + 2];
    _ball = [UIButton buttonWithType:UIButtonTypeCustom];
    _ball.frame = CGRectMake(20, 160, 54, 54);
    _ball.layer.cornerRadius = 27;
    _ball.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.75];
    _ball.layer.borderWidth = 2;
    _ball.layer.borderColor = [UIColor colorWithRed:0.97 green:0.61 blue:1.0 alpha:1].CGColor;
    [_ball setTitle:@"念" forState:UIControlStateNormal];
    _ball.titleLabel.font = [UIFont boldSystemFontOfSize:20];
    [_ball addTarget:self action:@selector(showPanel) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragBall:)];
    [_ball addGestureRecognizer:pan];
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(toggleEditGesture:)];
    [_ball addGestureRecognizer:lp];

    [_ballWindow.rootViewController.view addSubview:_ball];
}

- (void)dragBall:(UIPanGestureRecognizer *)g {
    CGPoint p = [g locationInView:_ballWindow.rootViewController.view];
    CGPoint c = _ball.center;
    _ball.center = CGPointMake(c.x + [g translationInView:_ballWindow.rootViewController.view].x,
                               c.y + [g translationInView:_ballWindow.rootViewController.view].y);
    [g setTranslation:CGPointZero inView:_ballWindow.rootViewController.view];
    (void)p;
}

- (void)toggleEditGesture:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) [self setEditing:!_editorWindow];
}

- (void)buildCrosshair {
    _crosshairWindow = [self makeWindowAt:JY_WINDOW_LEVEL + 1];
    _crosshairWindow.userInteractionEnabled = NO;
    _crosshair = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 26, 26)];
    _crosshair.center = _crosshairWindow.center;
    _crosshair.layer.borderColor = [UIColor colorWithRed:0 green:1 blue:0.4 alpha:0.9].CGColor;
    _crosshair.layer.borderWidth = 1;
    _crosshair.layer.cornerRadius = 13;
    _crosshair.hidden = ![JYConfig shared].root[@"crosshair"];
    [_crosshairWindow.rootViewController.view addSubview:_crosshair];
}

- (void)showPanel {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"念影游戏厅"
                                                                message:@"佳影游戏厅2 复刻 · 越狱版"
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    BOOL on = [[JYConfig shared].root[@"enabled"] boolValue];
    [ac addAction:[UIAlertAction actionWithTitle:(on ? @"关闭映射" : @"开启映射")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { [self toggleEnabled]; }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"选择键位方案" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { [self pickKeymap]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"编辑触点" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { [self setEditing:YES]; }]];
    BOOL ch = [[JYConfig shared].root[@"crosshair"] boolValue];
    [ac addAction:[UIAlertAction actionWithTitle:(ch ? @"关闭准星" : @"显示准星") style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [JYConfig shared].root[@"crosshair"] = @(!ch);
        [[JYConfig shared] save];
        self->_crosshair.hidden = ch;
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"重载配置" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { [[JYConfig shared] load]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"注销（Respring）" style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) { [self respring]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    ac.popoverPresentationController.sourceView = _ball;
    ac.popoverPresentationController.sourceRect = _ball.bounds;
    [_ballWindow.rootViewController presentViewController:ac animated:YES completion:nil];
}

- (void)pickKeymap {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"键位方案" message:nil
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *maps = [[JYConfig shared] keymaps];
    for (NSUInteger i = 0; i < maps.count; i++) {
        NSString *name = maps[i][@"name"] ?: [NSString stringWithFormat:@"方案 %lu", (unsigned long)i];
        [ac addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [JYConfig shared].root[@"active"] = @(i);
            [[JYConfig shared] save];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = _ball;
    ac.popoverPresentationController.sourceRect = _ball.bounds;
    [_ballWindow.rootViewController presentViewController:ac animated:YES completion:nil];
}

- (void)toggleEnabled {
    BOOL on = [[JYConfig shared].root[@"enabled"] boolValue];
    [JYConfig shared].root[@"enabled"] = @(!on);
    [[JYConfig shared] save];
    if (on) [self releaseAll];
}

- (void)respring {
    pid_t pid;
    const char *args[] = { "/usr/bin/killall", "-9", "SpringBoard", NULL };
    posix_spawn(&pid, "/usr/bin/killall", NULL, NULL, (char *const *)args, environ);
}

#pragma mark 输入采集

- (void)captureInput {
    if (@available(iOS 14.0, *)) {
        GCKeyboard *kb = GCKeyboard.coalesced;
        kb.keyboardInput.keyChangedHandler = ^(GCKeyboardInput *input, GCKeyboard *keyboard,
                                               GCKeyCode keyCode, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self handleKey:keyCode pressed:pressed]; });
        };
        [NSNotificationCenter.defaultCenter addObserverForName:GCKeyboardDidConnectNotification
                                                        object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *n) {
            GCKeyboard.coalesced.keyboardInput.keyChangedHandler = ^(GCKeyboardInput *input, GCKeyboard *k,
                                                                     GCKeyCode code, BOOL pressed) {
                [self handleKey:code pressed:pressed];
            };
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:GCMouseDidConnectNotification
                                                        object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *n) { [self bindMouse]; }];
        [self bindMouse];
    }
}

- (void)bindMouse API_AVAILABLE(ios(14.0)) {
    GCMouse *m = GCMouse.current;
    if (!m) return;
    __weak typeof(self) weakSelf = self;
    m.mouseInput.mouseMovedHandler = ^(GCMouseInput *mouse, CGFloat dx, CGFloat dy) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf handleMouseDelta:CGPointMake(dx, dy)]; });
    };
    m.mouseInput.rightButton.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf handleLookActive:pressed]; });
    };
}

#pragma mark 事件处理

- (void)handleKey:(GCKeyCode)code pressed:(BOOL)down {
    if (![[JYConfig shared].root[@"enabled"] boolValue]) return;
    if (_editorWindow) return;

    if (down) [_pressedKeys addObject:@(code)]; else [_pressedKeys removeObject:@(code)];

    NSArray *comps = [[JYConfig shared] components];
    for (NSUInteger i = 0; i < comps.count; i++) {
        NSMutableDictionary *c = comps[i];
        NSString *type = c[@"type"];
        if ([type isEqualToString:@"joystick"]) {
            NSDictionary *keys = c[@"keys"] ?: @{};
            NSMutableSet *dirs = _joystickDirs[@(i)] ?: [NSMutableSet set];
            for (NSString *dir in keys) {
                if ([keys[dir] intValue] == (int)code) {
                    if (down) [dirs addObject:dir]; else [dirs removeObject:dir];
                }
            }
            _joystickDirs[@(i)] = dirs;
            if (dirs.count == 0) [self releaseFinger:i];
        } else if ([type isEqualToString:@"touch"]) {
            if ([c[@"key"] intValue] != (int)code) continue;
            if (down) [self pressFinger:i component:c]; else [self releaseFinger:i];
        } else if ([type isEqualToString:@"macro"]) {
            if ([c[@"key"] intValue] != (int)code || !down) continue;
            [self playMacro:c];
        }
    }
}

- (void)handleMouseDelta:(CGPoint)d {
    if (![[JYConfig shared].root[@"enabled"] boolValue] || _editorWindow) return;
    if (!_lookActive) return;
    double sens = 1.0;
    for (NSDictionary *c in [[JYConfig shared] components]) {
        if ([c[@"type"] isEqualToString:@"look"]) { sens = [c[@"sensitivity"] doubleValue]; break; }
    }
    _lookOffset.x += d.x * sens;
    _lookOffset.y += d.y * sens;
    CGFloat lim = 90;
    _lookOffset.x = MAX(-lim, MIN(lim, _lookOffset.x));
    _lookOffset.y = MAX(-lim, MIN(lim, _lookOffset.y));
}

- (void)handleLookActive:(BOOL)active {
    if (![[JYConfig shared].root[@"enabled"] boolValue] || _editorWindow) return;
    NSDictionary *look = nil;
    for (NSDictionary *c in [[JYConfig shared] components]) {
        if ([c[@"type"] isEqualToString:@"look"]) { look = c; break; }
    }
    if (!look) return;
    if (!active) {
        _lookActive = NO;
        if (_lookFinger) [[JYTouchClient shared] send:JYCmdUp finger:_lookFinger point:_lookAnchor];
        _lookFinger = 0;
        return;
    }
    if (_lookActive) return;
    _lookActive = YES;
    _lookAnchor = [self pointOf:look];
    _lookOffset = CGPointZero;
    _lookFinger = [[JYTouchClient shared] allocFinger];
    [[JYTouchClient shared] send:JYCmdDown finger:_lookFinger point:_lookAnchor];
}

- (CGPoint)pointOf:(NSDictionary *)c {
    CGSize s = [UIScreen mainScreen].bounds.size;
    return CGPointMake([c[@"x"] doubleValue] * s.width, [c[@"y"] doubleValue] * s.height);
}

- (void)pressFinger:(NSUInteger)idx component:(NSDictionary *)c {
    if (_heldTouch[@(idx)]) return;
    int32_t f = [[JYTouchClient shared] allocFinger];
    _heldTouch[@(idx)] = @(f);
    [[JYTouchClient shared] send:JYCmdDown finger:f point:[self pointOf:c]];
}

- (void)releaseFinger:(NSUInteger)idx {
    NSNumber *f = _heldTouch[@(idx)];
    if (!f) return;
    NSDictionary *c = nil;
    NSArray *comps = [[JYConfig shared] components];
    if (idx < comps.count) c = comps[idx];
    [[JYTouchClient shared] send:JYCmdUp finger:f.intValue point:[self pointOf:c ?: @{@"x":@0.5,@"y":@0.5}]];
    [_heldTouch removeObjectForKey:@(idx)];
}

- (void)playMacro:(NSDictionary *)c {
    NSArray *steps = c[@"steps"];
    if (!steps.count) return;
    __block NSUInteger i = 0;
    __block int32_t f = [[JYTouchClient shared] allocFinger];
    __block void (^runNext)(void);
    __weak typeof(self) weakSelf = self;
    runNext = ^{
        if (i >= steps.count) {
            [[JYTouchClient shared] send:JYCmdUp finger:f point:[weakSelf pointOf:steps.lastObject]];
            return;
        }
        NSDictionary *s = steps[i++];
        CGPoint p = [weakSelf pointOf:s];
        [[JYTouchClient shared] send:JYCmdDown finger:f point:p];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [[JYTouchClient shared] send:JYCmdMove finger:f point:p];
            double delay = [s[@"delay"] doubleValue] ?: 0.1;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [[JYTouchClient shared] send:JYCmdUp finger:f point:p];
                runNext();
            });
        });
    };
    runNext();
}

- (void)releaseAll {
    NSArray *comps = [[JYConfig shared] components];
    for (NSUInteger i = 0; i < comps.count; i++) [self releaseFinger:i];
    [_joystickDirs removeAllObjects];
    if (_lookFinger) { [[JYTouchClient shared] send:JYCmdUp finger:_lookFinger point:_lookAnchor]; _lookFinger = 0; }
}

#pragma mark 60Hz 引擎

- (void)tick {
    if (![[JYConfig shared].root[@"enabled"] boolValue]) return;
    if (_editorWindow) return;

    NSArray *comps = [[JYConfig shared] components];
    CGSize s = [UIScreen mainScreen].bounds.size;

    // 摇杆
    for (NSNumber *key in _joystickDirs.allKeys) {
        NSUInteger idx = key.unsignedIntegerValue;
        if (idx >= comps.count) continue;
        NSSet *dirs = _joystickDirs[key];
        if (!dirs.count) continue;
        NSDictionary *c = comps[idx];
        CGPoint center = [self pointOf:c];
        CGFloat r = [c[@"radius"] doubleValue] * s.width * 0.9;
        CGPoint v = CGPointZero;
        if ([dirs containsObject:@"up"]) v.y -= 1;
        if ([dirs containsObject:@"down"]) v.y += 1;
        if ([dirs containsObject:@"left"]) v.x -= 1;
        if ([dirs containsObject:@"right"]) v.x += 1;
        if (v.x == 0 && v.y == 0) continue;
        CGFloat len = sqrt(v.x * v.x + v.y * v.y);
        CGPoint target = CGPointMake(center.x + v.x / len * r, center.y + v.y / len * r);

        NSNumber *f = _heldTouch[@(idx)];
        if (!f) {
            int32_t nf = [[JYTouchClient shared] allocFinger];
            _heldTouch[@(idx)] = @(nf);
            [[JYTouchClient shared] send:JYCmdDown finger:nf point:center];
        } else {
            [[JYTouchClient shared] send:JYCmdMove finger:f.intValue point:target];
        }
    }

    // 鼠标视角：持续把累计位移送出去，再逐帧回中，形成连续转视角
    if (_lookActive && _lookFinger) {
        CGPoint p = CGPointMake(_lookAnchor.x + _lookOffset.x, _lookAnchor.y + _lookOffset.y);
        [[JYTouchClient shared] send:JYCmdMove finger:_lookFinger point:p];
        _lookOffset.x *= 0.55;
        _lookOffset.y *= 0.55;
        if (fabs(_lookOffset.x) < 0.5 && fabs(_lookOffset.y) < 0.5) _lookOffset = CGPointZero;
    }
}

#pragma mark 触点编辑器

- (void)setEditing:(BOOL)editing {
    if (!editing) {
        [[JYConfig shared] save];
        _editorWindow.hidden = YES;
        _editorWindow = nil;
        [_editorRoot removeFromSuperview];
        _editorRoot = nil;
        return;
    }
    if (_editorWindow) return;
    [self releaseAll];
    _editorWindow = [self makeWindowAt:JY_WINDOW_LEVEL + 3];
    _editorRoot = [[UIView alloc] initWithFrame:_editorWindow.bounds];
    _editorRoot.backgroundColor = [UIColor colorWithWhite:0 alpha:0.15];
    [_editorWindow.rootViewController.view addSubview:_editorRoot];

    NSArray *comps = [[JYConfig shared] components];
    for (NSUInteger i = 0; i < comps.count; i++) {
        NSDictionary *c = comps[i];
        CGPoint p = [self pointOf:c];
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 64, 30)];
        l.center = p;
        l.text = c[@"name"] ?: c[@"type"];
        l.textAlignment = NSTextAlignmentCenter;
        l.font = [UIFont boldSystemFontOfSize:11];
        l.textColor = [UIColor whiteColor];
        l.backgroundColor = [UIColor colorWithRed:0.2 green:0.6 blue:1 alpha:0.85];
        l.layer.cornerRadius = 8;
        l.clipsToBounds = YES;
        l.userInteractionEnabled = YES;
        l.tag = i;
        [l addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragPoint:)]];
        [_editorRoot addSubview:l];
    }

    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    done.frame = CGRectMake(_editorRoot.bounds.size.width - 90, 60, 70, 36);
    [done setTitle:@"完成" forState:UIControlStateNormal];
    [done addTarget:self action:@selector(finishEditing) forControlEvents:UIControlEventTouchUpInside];
    [_editorRoot addSubview:done];
}

- (void)dragPoint:(UIPanGestureRecognizer *)g {
    UILabel *l = (UILabel *)g.view;
    CGPoint d = [g translationInView:_editorRoot];
    l.center = CGPointMake(l.center.x + d.x, l.center.y + d.y);
    [g setTranslation:CGPointZero inView:_editorRoot];

    CGSize s = [UIScreen mainScreen].bounds.size;
    NSMutableDictionary *c = [JYConfig shared].components[l.tag];
    c[@"x"] = @(MAX(0.02, MIN(0.98, l.center.x / s.width)));
    c[@"y"] = @(MAX(0.02, MIN(0.98, l.center.y / s.height)));
}

- (void)finishEditing { [self setEditing:NO]; }

@end

#pragma mark - 启动

__attribute__((constructor))
static void JYSpringBoardInit(void)
{
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [[JYEngine shared] start];
    });
}
