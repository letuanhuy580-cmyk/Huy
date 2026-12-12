# Direct-IPA build: plain dynamic library, without a jailbreak tweak-loader dependency.
# Theos builds a universal arm64 + arm64e library from this one target.
ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = FloatingBrowser
FloatingBrowser_FILES = Tweak.xm
FloatingBrowser_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
FloatingBrowser_FRAMEWORKS = UIKit WebKit
FloatingBrowser_INSTALL_PATH = /usr/lib

include $(THEOS_MAKE_PATH)/library.mk
