// JYCommon.h —— SpringBoard 侧与 backboardd 侧共享的协议定义
#ifndef JY_COMMON_H
#define JY_COMMON_H

#import <Foundation/Foundation.h>

#define JY_PORT_NAME   @"com.nian.jyhall.touch"
#define JY_CONFIG_DIR  @"/var/mobile/Library/Application Support/com.nian.jyhall"
#define JY_CONFIG_PATH @"/var/mobile/Library/Application Support/com.nian.jyhall/keymap.json"

typedef struct __attribute__((packed)) {
    int32_t cmd;      // 0 = down, 1 = move, 2 = up
    int32_t finger;   // 0..9，同一 finger 的 down/move/up 构成一次触摸
    float   x;        // 屏幕坐标（point，竖屏基准）
    float   y;
} JYTouchMsg;

enum {
    JYCmdDown = 0,
    JYCmdMove = 1,
    JYCmdUp   = 2,
};

// 悬浮球 / 面板的窗口层级
#define JY_WINDOW_LEVEL (UIWindowLevelAlert + 100)

#endif
