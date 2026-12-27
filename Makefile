export TARGET := iphone:clang:latest:15.0
export ARCHS := arm64 arm64e
export THEOS_PACKAGE_SCHEME := roothide
export DEBUG := 0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = RFPCore

RFPCore_FILES = Tweak.xm RFPStore.m RFPWipe.m RFPOverlay.m
RFPCore_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable -Wno-objc-missing-super-calls
RFPCore_FRAMEWORKS = Foundation UIKit CoreFoundation QuartzCore AdSupport Security
RFPCore_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard"
