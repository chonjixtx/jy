// BackboardService.x —— 注入到 backboardd，把 SpringBoard 发来的触摸消息
// 转成 IOHID Digitizer 事件，从系统 HID 管线送进前台 App。
//
// 原理：backboardd 本身持有 HID 事件的派发权限，IOHIDEventSystemClientDispatchEvent
// 在同一进程内派发会被 backboardd 的 event service 当作真实触摸处理。
// 这也正是原版 BackboardService.dylib 走的路径（其符号表里有
// IOHIDEventCreateDigitizerEvent / IOHIDEventCreateDigitizerFingerEvent /
// IOHIDEventAppendEvent / performDigitizerEvent / EventBridge）。

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <mach/mach_time.h>
#import "JYCommon.h"

typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;

extern IOHIDEventRef IOHIDEventCreateDigitizerEvent(CFAllocatorRef allocator,
                                                    uint64_t timeStamp,
                                                    int type,
                                                    uint32_t index,
                                                    uint32_t identity,
                                                    uint32_t eventMask,
                                                    uint32_t buttonMask,
                                                    double x, double y, double z,
                                                    double tipPressure, double twist,
                                                    Boolean range, Boolean touch,
                                                    Boolean options);
extern IOHIDEventRef IOHIDEventCreateDigitizerFingerEvent(CFAllocatorRef allocator,
                                                          uint64_t timeStamp,
                                                          uint32_t index,
                                                          uint32_t identity,
                                                          uint32_t eventMask,
                                                          double tipPressure,
                                                          double twist,
                                                          Boolean range,
                                                          Boolean touch,
                                                          Boolean options);
extern void IOHIDEventAppendEvent(IOHIDEventRef parent, IOHIDEventRef child, uint32_t order);
extern void IOHIDEventSetFloatValue(IOHIDEventRef event, uint32_t field, double value);
extern void IOHIDEventSetIntegerValue(IOHIDEventRef event, uint32_t field, int value);
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern void IOHIDEventSystemClientDispatchEvent(IOHIDEventSystemClientRef client, IOHIDEventRef event);

// IOHIDEventTypes.h 里的常量（私有头，手写值）
enum { kIOHIDDigitizerTransducerTypeHand = 3 };

enum {
    kIOHIDDigitizerEventRange    = 0x00000001,
    kIOHIDDigitizerEventTouch    = 0x00000002,
    kIOHIDDigitizerEventPosition = 0x00000004,
    kIOHIDDigitizerEventStart    = 0x00000100,
};

enum {
    kIOHIDEventFieldDigitizerX        = 0x000B0000,
    kIOHIDEventFieldDigitizerY        = 0x000B0001,
    kIOHIDEventFieldDigitizerIdentity = 0x000B0007,
};

static IOHIDEventSystemClientRef gClient = NULL;
static CFMessagePortRef          gPort   = NULL;
static CFMutableSetRef           gHeld   = NULL;   // 当前按下的 finger，防止重复 down

static void JYDispatch(int32_t cmd, int32_t finger, double x, double y)
{
    if (!gClient) gClient = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!gClient) return;

    uint32_t identity = 0x2A00 + (uint32_t)finger;
    uint32_t mask = 0;
    Boolean range = true, touch = true;

    switch (cmd) {
        case JYCmdDown:
            mask = kIOHIDDigitizerEventRange | kIOHIDDigitizerEventTouch | kIOHIDDigitizerEventStart;
            break;
        case JYCmdMove:
            mask = kIOHIDDigitizerEventPosition;
            break;
        default: // JYCmdUp
            mask = kIOHIDDigitizerEventRange | kIOHIDDigitizerEventTouch;
            range = false;
            touch = false;
            break;
    }

    uint64_t ts = mach_absolute_time();

    // 手指事件必须挂在一个 hand 父事件下，单独派发 finger 事件系统会丢弃
    IOHIDEventRef hand = IOHIDEventCreateDigitizerEvent(kCFAllocatorDefault, ts,
                                                        kIOHIDDigitizerTransducerTypeHand,
                                                        0, identity, 0, 0,
                                                        0, 0, 0, 0, 0,
                                                        false, false, false);
    IOHIDEventRef f = IOHIDEventCreateDigitizerFingerEvent(kCFAllocatorDefault, ts,
                                                           (uint32_t)finger, identity,
                                                           mask, 1.0, 0.0,
                                                           range, touch, false);
    if (!hand || !f) {
        if (hand) CFRelease(hand);
        if (f) CFRelease(f);
        return;
    }
    IOHIDEventSetIntegerValue(f, kIOHIDEventFieldDigitizerIdentity, (int)identity);
    IOHIDEventSetFloatValue(f, kIOHIDEventFieldDigitizerX, x);
    IOHIDEventSetFloatValue(f, kIOHIDEventFieldDigitizerY, y);
    IOHIDEventAppendEvent(hand, f, 0);

    IOHIDEventSystemClientDispatchEvent(gClient, hand);

    CFRelease(f);
    CFRelease(hand);
}

static CFDataRef JYPortCallout(CFMessagePortRef port, SInt32 msgid, CFDataRef data, void *info)
{
    if (data && CFDataGetLength(data) >= (CFIndex)sizeof(JYTouchMsg)) {
        JYTouchMsg m;
        CFDataGetBytes(data, CFRangeMake(0, sizeof(m)), (UInt8 *)&m);
        JYDispatch(m.cmd, m.finger, m.x, m.y);
    }
    return NULL;
}

__attribute__((constructor))
static void JYBackboardInit(void)
{
    gHeld = CFSetCreateMutable(kCFAllocatorDefault, 0, NULL);

    CFMessagePortContext ctx = {0, NULL, NULL, NULL, NULL};
    gPort = CFMessagePortCreateLocal(kCFAllocatorDefault,
                                     (__bridge CFStringRef)JY_PORT_NAME,
                                     JYPortCallout, &ctx, NULL);
    if (!gPort) return;   // 端口被占用：已有实例在跑
    CFRunLoopSourceRef src = CFMessagePortCreateRunLoopSource(kCFAllocatorDefault, gPort, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
    if (src) CFRelease(src);
}
