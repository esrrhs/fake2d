#if defined(__APPLE__)

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

#define GLFW_EXPOSE_NATIVE_COCOA
#include <GLFW/glfw3.h>
#include <GLFW/glfw3native.h>

#include <dispatch/dispatch.h>
#include <cstring>

#include "platform/window.h"

namespace {

struct CocoaImeRect {
    int x = 0;
    int y = 0;
    int h = 0;
    bool valid = false;
};

static const void *kImeRectKey = &kImeRectKey;
static const void *kImeOwnerKey = &kImeOwnerKey;
using FirstRectImp = NSRect (*)(id, SEL, NSRange, NSRangePointer);
static FirstRectImp gOrigFirstRect = nullptr;

using SetMarkedImp = void (*)(id, SEL, id, NSRange, NSRange);
using UnmarkImp = void (*)(id, SEL);
using InsertTextImp = void (*)(id, SEL, id, NSRange);
static SetMarkedImp gOrigSetMarked = nullptr;
static UnmarkImp gOrigUnmark = nullptr;
static InsertTextImp gOrigInsertText = nullptr;

NSRect Fake2dFirstRectForCharRange(id self, SEL _cmd, NSRange range, NSRangePointer actualRange) {
    NSView *view = static_cast<NSView *>(self);
    NSValue *val = static_cast<NSValue *>(objc_getAssociatedObject(view, kImeRectKey));
    if (val != nil && [view window] != nil) {
        CocoaImeRect r{};
        [val getValue:&r];
        if (r.valid && r.h > 0) {
            const NSRect bounds = [view bounds];
            const CGFloat flippedY = [view isFlipped]
                                         ? static_cast<CGFloat>(r.y)
                                         : (bounds.size.height - static_cast<CGFloat>(r.y + r.h));
            const NSRect localRect = NSMakeRect(static_cast<CGFloat>(r.x), flippedY, 2.0,
                                                static_cast<CGFloat>(r.h));
            const NSRect winRect = [view convertRect:localRect toView:nil];
            const NSRect screenRect = [[view window] convertRectToScreen:winRect];
            if (actualRange) {
                *actualRange = NSMakeRange(0, 0);
            }
            return screenRect;
        }
    }
    if (gOrigFirstRect) {
        return gOrigFirstRect(self, _cmd, range, actualRange);
    }
    return NSZeroRect;
}

void EnsureImeSwizzleInstalled(NSView *view) {
    if (view == nil) {
        return;
    }
    static dispatch_once_t once;
    static Class installed_cls = Nil;
    Class cls = [view class];
    dispatch_once(&once, ^{
        SEL sel = @selector(firstRectForCharacterRange:actualRange:);
        Method m = class_getInstanceMethod(cls, sel);
        if (m != nullptr) {
            gOrigFirstRect = reinterpret_cast<FirstRectImp>(
                method_setImplementation(m, reinterpret_cast<IMP>(Fake2dFirstRectForCharRange)));
            installed_cls = cls;
        }
    });
    (void)installed_cls;
}

NSString *MarkedStringFrom(id string) {
    if (string == nil) {
        return @"";
    }
    if ([string isKindOfClass:[NSAttributedString class]]) {
        return [static_cast<NSAttributedString *>(string) string];
    }
    if ([string isKindOfClass:[NSString class]]) {
        return static_cast<NSString *>(string);
    }
    return @"";
}

void EmitCompositionFromView(id self, NSString *text) {
    NSView *view = static_cast<NSView *>(self);
    NSValue *val = static_cast<NSValue *>(objc_getAssociatedObject(view, kImeOwnerKey));
    if (val == nil) {
        return;
    }
    fake2d::platform::Window *owner = nullptr;
    [val getValue:&owner];
    if (owner == nullptr) {
        return;
    }
    if (text == nil || [text length] == 0) {
        owner->EmitImeComposition("", 0);
        return;
    }
    const char *utf8 = [text UTF8String];
    if (utf8 == nullptr) {
        owner->EmitImeComposition("", 0);
        return;
    }
    owner->EmitImeComposition(utf8, static_cast<int>(std::strlen(utf8)));
}

void Fake2dSetMarkedText(id self, SEL _cmd, id string, NSRange selectedRange,
                         NSRange replacementRange) {
    if (gOrigSetMarked) {
        gOrigSetMarked(self, _cmd, string, selectedRange, replacementRange);
    }
    EmitCompositionFromView(self, MarkedStringFrom(string));
}

void Fake2dUnmarkText(id self, SEL _cmd) {
    if (gOrigUnmark) {
        gOrigUnmark(self, _cmd);
    }
    EmitCompositionFromView(self, @"");
}

void Fake2dInsertText(id self, SEL _cmd, id string, NSRange replacementRange) {
    EmitCompositionFromView(self, @"");
    if (gOrigInsertText) {
        gOrigInsertText(self, _cmd, string, replacementRange);
    }
}

void EnsureCompositionSwizzleInstalled(NSView *view) {
    if (view == nil) {
        return;
    }
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class cls = [view class];
        Method setMarked = class_getInstanceMethod(
            cls, @selector(setMarkedText:selectedRange:replacementRange:));
        if (setMarked != nullptr) {
            gOrigSetMarked = reinterpret_cast<SetMarkedImp>(method_setImplementation(
                setMarked, reinterpret_cast<IMP>(Fake2dSetMarkedText)));
        }
        Method unmark = class_getInstanceMethod(cls, @selector(unmarkText));
        if (unmark != nullptr) {
            gOrigUnmark = reinterpret_cast<UnmarkImp>(
                method_setImplementation(unmark, reinterpret_cast<IMP>(Fake2dUnmarkText)));
        }
        Method insert = class_getInstanceMethod(
            cls, @selector(insertText:replacementRange:));
        if (insert != nullptr) {
            gOrigInsertText = reinterpret_cast<InsertTextImp>(method_setImplementation(
                insert, reinterpret_cast<IMP>(Fake2dInsertText)));
        }
    });
}

} // namespace

namespace fake2d::platform::detail {

void SetCocoaImeCursorRect(GLFWwindow *handle, int window_x, int window_y, int line_height) {
    if (!handle) {
        return;
    }
    NSWindow *nswin = glfwGetCocoaWindow(handle);
    if (nswin == nil) {
        return;
    }
    NSView *view = [nswin contentView];
    if (view == nil) {
        return;
    }
    EnsureImeSwizzleInstalled(view);
    CocoaImeRect rect{window_x, window_y, line_height, line_height > 0};
    NSValue *val = [NSValue valueWithBytes:&rect objCType:@encode(CocoaImeRect)];
    objc_setAssociatedObject(view, kImeRectKey, val, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void ClearCocoaImeCursorRect(GLFWwindow *handle) {
    if (!handle) {
        return;
    }
    NSWindow *nswin = glfwGetCocoaWindow(handle);
    if (nswin == nil) {
        return;
    }
    NSView *view = [nswin contentView];
    if (view != nil) {
        objc_setAssociatedObject(view, kImeRectKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
}

void InstallCocoaImeCompositionHooks(GLFWwindow *handle, Window *owner) {
    if (!handle || !owner) {
        return;
    }
    NSWindow *nswin = glfwGetCocoaWindow(handle);
    if (nswin == nil) {
        return;
    }
    NSView *view = [nswin contentView];
    if (view == nil) {
        return;
    }
    EnsureCompositionSwizzleInstalled(view);
    NSValue *val = [NSValue valueWithBytes:&owner objCType:@encode(fake2d::platform::Window *)];
    objc_setAssociatedObject(view, kImeOwnerKey, val, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void ClearCocoaImeCompositionHooks(GLFWwindow *handle) {
    if (!handle) {
        return;
    }
    NSWindow *nswin = glfwGetCocoaWindow(handle);
    if (nswin == nil) {
        return;
    }
    NSView *view = [nswin contentView];
    if (view != nil) {
        objc_setAssociatedObject(view, kImeOwnerKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
}

} // namespace fake2d::platform::detail

#endif
