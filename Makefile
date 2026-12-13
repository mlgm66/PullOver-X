TARGET := iphone:clang:latest:15.0
ARCHS := arm64 arm64e
FINALPACKAGE := 1

include $(THEOS)/makefiles/common.mk
include $(THEOS_MAKE_PATH)/aggregate.mk
