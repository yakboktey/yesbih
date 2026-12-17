TARGET = iphone:clang:latest:13.0
ARCHS = arm64
LIBRARY_NAME = MLSkin
MLSkin_FILES = MLSkin.m
MLSkin_FRAMEWORKS = Foundation UIKit
MLSkin_CFLAGS = -fobjc-arc -O2 -fvisibility=hidden
include $(THEOS)/makefiles/library.mk
