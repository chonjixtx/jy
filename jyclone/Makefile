# 念影游戏厅（佳影游戏厅2 复刻）—— 越狱 rootless 工程
ARCHS = arm64 arm64e
TARGET = iphone:clang:16.5:14.0
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = JySpringBoard JyBackboard

JySpringBoard_FILES = Tweak/SpringBoardService.xm
JySpringBoard_FRAMEWORKS = UIKit Foundation GameController QuartzCore
JySpringBoard_PRIVATE_FRAMEWORKS =
JySpringBoard_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function

JyBackboard_FILES = Tweak/BackboardService.x
JyBackboard_FRAMEWORKS = Foundation CoreGraphics
JyBackboard_CFLAGS = -fobjc-arc -Wno-unused-function

include $(THEOS_MAKE_PATH)/tweak.mk

TOOL_NAME = jyhalld
jyhalld_FILES = daemon/main.m
jyhalld_INSTALL_PATH = /usr/local/bin
jyhalld_FRAMEWORKS = Foundation

include $(THEOS_MAKE_PATH)/tool.mk

after-install::
	install.exec "killall -9 SpringBoard backboardd"
