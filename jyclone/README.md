# 念影游戏厅（`com.nian.jyhall`）—— 佳影游戏厅2 复刻工程

对标对象：`http://apt.jyyxt.online/3a` 上的 `com.zjx.ldys3` 2.16.83（iphoneos-arm64e，rootless，依赖 ellekit）。
逆向结论见本文件末尾“原版解剖”，下面是可以直接编译的复刻实现。

## 一、架构对照

| 层 | 原版 | 本工程 | 说明 |
|---|---|---|---|
| SpringBoard 注入 | `SpringBoardService.dylib`（14MB，含 OpenCV / 识别 / 键位编辑器） | `JySpringBoard.dylib` | 悬浮球、面板、键位编辑、HID 采集、映射引擎 |
| backboardd 注入 | `BackboardService.dylib`（244KB） | `JyBackboard.dylib` | 把触摸指令变成 `IOHIDEvent` 数字器事件派发进系统 |
| 守护进程 | `/usr/local/bin/ldysdaemon` + `com.zjx.ldysdaemon.plist` | `/usr/local/bin/jyhalld` + `com.nian.jyhalld.plist` | 配置目录属主维护、KeepAlive |
| 跨进程通道 | `EventBridge` + CFNotification | `CFMessagePort`（`com.nian.jyhall.touch`） | 二进制结构体，60Hz 无压力 |
| 配置 | `.../com.zjx.ldys3/*.json` + 资源包 | `.../com.nian.jyhall/keymap.json` | JSON，归一化坐标 0..1 |
| 外设采集 | `IOHIDEventSystemClient` + `RegisterEventCallback` | `GCKeyboard` / `GCMouse`（公开 API，iOS 14+） | 少踩私有符号，稳定性优先 |
| 分发 | ela 风格 flat APT 源（Sileo） | `tools/mkrepo.ps1` 一键生成 | 同一套 Sileo 安装体验 |

## 二、目录

```
jyclone/
├── Makefile                  # 两个 tweak + 一个 tool，rootless
├── control                   # deb 控制信息
├── Tweak/
│   ├── JYCommon.h            # 共享协议：端口名、配置路径、触摸消息结构
│   ├── BackboardService.x    # digitizer 注入端
│   └── SpringBoardService.xm # 悬浮层 + 输入 + 映射引擎 + 触点编辑器
├── daemon/main.m             # jyhalld
├── layout/                   # 会被打进 deb 的固定文件（过滤器 plist、LaunchDaemon）
└── tools/mkrepo.ps1          # deb → Sileo 源（Packages / Packages.gz / Release / index.html）
```

## 三、出成品源（不用自己装 Theos）

把整个 `jyclone` 目录推到自己 GitHub 仓库，`.github/workflows/build.yml` 会在 macOS runner 上自动：

1. 装 Theos + iPhoneOS16.5 SDK
2. `make package FINALPACKAGE=1` 编出 `com.nian.jyhall_1.0.0_iphoneos-arm64.deb`
3. 跑 `tools/mkrepo.sh` 生成 flat 源（`Packages` / `Packages.gz` / `Release` / `index.html`）
4. 推到 `gh-pages` 分支

仓库 Settings → Pages → Source 选 `gh-pages`，源地址就是：

```
https://<你的GitHub用户名>.github.io/<仓库名>
```

Sileo 加这个地址即可下载安装。改代码后 push 一次，源自动更新。

本机有 Theos（macOS / Linux）时一条命令等价：

```bash
./tools/build.sh http://<你的地址>:8080
```

## 四、本机构建

macOS 或已装 Theos 的 Linux 上：

```bash
export THEOS=~/theos
export PATH=$THEOS/bin:$PATH
make clean && make package FINALPACKAGE=1
# 产出 packages/com.nian.jyhall_1.0.0_iphoneos-arm64.deb
```

- `ARCHS = arm64 arm64e`：与原版一致的双切片。
- `THEOS_PACKAGE_SCHEME = rootless`：安装到 `/var/jb`，Dopamine / palera1n rootless 直接可用。
- 依赖 `ellekit`（rootless 环境的 hook 框架）。若目标机是 roothide，把 `control` 的 `Depends` 改成 `roothide`，并让 Theos 用 `roothide` scheme 打包。

## 五、装到手机

```bash
# USB 直装
make install THEOS_DEVICE_IP=<手机IP>

# 或走源（双架构，避免设备是 iphoneos-arm64 时源显示为空）
.\tools\mkrepo.ps1 -DebDir .\packages -OutDir .\repo -BaseUrl http://<PC-IP>:8099 `
    -Archs iphoneos-arm64,iphoneos-arm64e
.\tools\serve.ps1 -Root .\repo -Prefix http://+:8099/
```

`-Archs` 每个架构各出一条包条目；`Architecture` 对不上的 deb 会被重打包（只重写 `control.tar.gz` 的 `Architecture`，payload 与 Mach-O 原样保留），所以 arm64 设备也能在源里看到包。

先自检再上手机：

```powershell
.\tools\mkdeb.ps1 -OutDir .\packages -Package com.nian.jyhall.demo -Version 1.0.0 -Arch iphoneos-arm64e
# 手机 Safari 打开 http://<PC-IP>:8099/Packages 必须看到纯文本，而不是 404 或目录列表
```

手机上 Sileo → 添加源 → `http://<你的地址>:8080` → 安装“念影游戏厅”。

验证顺序：

1. `dpkg -l | grep nian` 有包，`/var/jb/Library/MobileSubstrate/DynamicLibraries/` 下两个 dylib + plist 都在。
2. 桌面出现悬浮球“念”，点开有面板。
3. `launchctl list | grep jyhalld` 能看到守护进程。
4. 进游戏，按 W/A/S/D 人物移动，鼠标右键按住转视角，空格开火。
5. 长按悬浮球 → 编辑触点，拖到技能键位置，点“完成”，配置写回 `keymap.json`。

## 六、关键实现说明

**触摸注入为什么放在 backboardd。** `backboardd` 自己就是 HID 事件的消费者和派发者，在它进程内 `IOHIDEventSystemClientDispatchEvent` 一条 `Digitizer/Finger` 事件，等价于屏幕真的被按了一下，前台 App 无需任何注入。原版 `BackboardService.dylib` 的符号表里就是 `IOHIDEventCreateDigitizerEvent`、`IOHIDEventCreateDigitizerFingerEvent`、`IOHIDEventAppendEvent`、`IOHIDEventSetFloatValue`、`performDigitizerEvent`、`startEventbridge`，走的同一条路。

**手指事件必须挂 hand 父事件。** 单独派发 finger 事件系统会丢；`hand` + `finger` 且 `eventMask` 带 `Range|Touch|Start`，抬起时把 `range/touch` 置 false。

**视角（look）的实现。** 鼠标位移不是触摸绝对坐标，做法是：右键按下 → 在视角锚点 down 一根手指；每帧把累计 delta 送去 move，再把 delta 乘 0.55 衰减。等价于“手指在屏幕上持续小幅拖动”，游戏收到的是连续滑动，视角跟着转。

**摇杆。** 按下方向键后在摇杆中心 down 一根手指，再每帧 move 到 `center + dir * radius`，方向键全松才 up。只有一根手指，避免多点冲突。

**坐标系。** 配置里存 0..1 归一化坐标，运行时乘 `UIScreen.bounds`，换机型不用重调。

## 七、原版解剖（实测记录）

拉取源与包：

```bash
curl -s http://apt.jyyxt.online/3a/Release
curl -s http://apt.jyyxt.online/3a/Packages.bz2 | bzip2 -d
# Filename 指向 ../packages/，实际地址：
# https://apt.jyyxt.online/packages/com.zjx.ldys3_2.16.83_iphoneos-arm64e.deb
```

`Release` 内容（flat 源）：`Origin/Label = 佳影游戏厅2-纵享丝滑`，`Architectures: iphoneos-arm64e`，`Components: main`。

包内清单：

```
Applications/                                   （空，UI 全在 SpringBoard 里）
Library/MobileSubstrate/DynamicLibraries/SpringBoardService.dylib   14,099,792 B
Library/MobileSubstrate/DynamicLibraries/SpringBoardService.plist   → Bundles: com.apple.springboard
Library/MobileSubstrate/DynamicLibraries/BackboardService.dylib       243,888 B
Library/MobileSubstrate/DynamicLibraries/BackboardService.plist     → Bundles: com.apple.backboardd
Library/LaunchDaemons/com.zjx.ldysdaemon.plist                      → /usr/local/bin/ldysdaemon, KeepAlive
usr/local/bin/ldysdaemon                                              172,224 B
var/mobile/Library/Application Support/com.zjx.ldys3/
    pubg_extension/{RCConfig, assets/<分辨率>/pubgm_weapons/*.JPG}
    gnyx_extension/{RCConfig, assets/.../weapons/*.JPG}          ← 高能英雄
    general_rc_extension/RCConfig
    .debug/Debug-iphoneos/spresource.bundle/                     ← nib + 贴图
```

Mach-O 都是 fat：`arm64 (subtype 0)` + `arm64e (subtype 2)`。

符号与字符串里能确认的设计：

- 注入层：`IOHIDEventCreateDigitizerEvent` / `IOHIDEventCreateDigitizerFingerEvent` / `IOHIDEventAppendEvent` / `IOHIDEventSetFloatValue` / `IOHIDEventRemoveEvent` / `IOHIDServiceEventCallback(New)` / `performDigitizerEvent` / `EventBridge` / `touchEventService` / `touchEventTarget`。
- 采集层：`IOHIDEventSystemClientCreate` / `RegisterEventCallback` / `ScheduleWithRunLoop`，即监听键盘与鼠标的原始 HID 事件。
- 功能层：`FloatingBallWindow`、`RootFloatingPanelWindow`、`BaseFloatingView`、`Keymap` / `KeymapEditor`、`JoystickManager`、`MacroOperationBase` / `MacroOperationSwipeEnd`、`CrosshairUserSettings`、`NormalTouchPointComponentProperty`、`SwipeTouchPointComponentProperty`、`TriggerRecoilControlComponentProperty`。
- 云能力：`http://api.jyyxt.vip` 上的 `/v2/keymap/{id}`、`/v2/keymap/share/...?prefix=`、`/v2/keymap_list/...`，键位方案带 `share_code` 分享；另有 `apple-magnifier://install?url=.../ldysapp-*.ipa` 的旁路安装入口。
- 反调试：`shared/antidebugging/TestClass.xm`（编译路径泄漏：`/Users/jason/Code/ldys3/...`）。
- 识别层：静态链接 OpenCV（`build-arm64e-iphoneos`），配合 `PubgRecognitionMapEditor` / `GnyxRecognitionMapEditor` / `GnyxWeaponRecognizer` / `GnyxScopeRecognizer` / `GnyxMuzzleRecognizer` / `RCConfig`，做“截图 → 模板匹配 → 武器/开镜/枪口状态 → 动态压枪”。这是原版 14MB 体积的主要来源。

## 八、压枪识别模块怎么补（本工程预留位）

不引 OpenCV，用系统 Vision 就能做同一件事：

1. 取前台画面：`<QuartzCore/CADisplayLink>` + `UIScreen` 的 `snapshotView` 拿不到他 App 的画面，SpringBoard 里用 `CARenderServerRenderDisplay` 或私有 `_UICanvas` 截图；
2. `VNImageRequestHandler` 跑 `VNTemplateMatchingRequest`（iOS 16+）或自己算 SSIM，比对 `assets/<分辨率>/weapons/*.JPG` 模板；
3. 命中 `scope` 模板 → 进入开镜状态；命中 `weapon` 模板 → 切换当前枪械的压枪曲线；
4. 开火期间按曲线在每帧给 look 手指叠加 `dy`，即“压枪”。

配置结构已经为它留了 `general_rc_extension` / `pubg_extension` 同名目录，模板图按 `assets/<分辨率>/weapons/N.JPG` 放进去即可。
