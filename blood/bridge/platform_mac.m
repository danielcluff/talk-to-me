/*
 * macOS platform integration for the Blood app.
 *
 * This file only adapts system frameworks that Blood's UI packages do not
 * expose: Services, Open With, Accessibility selected text, Finder selection,
 * speech/microphone permission and capture, and launch-at-login. It contains
 * no app state, layout or API logic; every result is handed back to Blood as
 * bytes or a queued JSON event.
 */
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#import <ServiceManagement/ServiceManagement.h>
#import <Speech/Speech.h>

#include <objc/runtime.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>


extern void btm_wake_notify(void);

/* ------------------------------------------------------------ byte helpers */

static NSString *btm_nsstring(const char *p, size_t n) {
    if (!p || n == 0) return @"";
    return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding] ?: @"";
}

static size_t btm_copy_out(const void *src, size_t n, char *out, size_t cap) {
    if (!out || cap == 0) return n;
    size_t w = n < cap - 1 ? n : cap - 1;
    if (w && src) memcpy(out, src, w);
    out[w] = '\0';
    return w;
}

/* ------------------------------------------------------------ event queue */

typedef struct BtmPlatformNode {
    char *json;
    struct BtmPlatformNode *next;
} BtmPlatformNode;

static pthread_mutex_t g_event_mu = PTHREAD_MUTEX_INITIALIZER;
static BtmPlatformNode *g_event_head = NULL;
static BtmPlatformNode *g_event_tail = NULL;

static void btm_enqueue_json(NSString *json) {
    if (json.length == 0) return;
    BtmPlatformNode *node = calloc(1, sizeof(BtmPlatformNode));
    if (!node) return;
    node->json = strdup(json.UTF8String);
    if (!node->json) {
        free(node);
        return;
    }
    pthread_mutex_lock(&g_event_mu);
    if (g_event_tail) g_event_tail->next = node;
    else g_event_head = node;
    g_event_tail = node;
    pthread_mutex_unlock(&g_event_mu);
    btm_wake_notify();
}

static void btm_emit(NSDictionary *event) {
    if (![NSJSONSerialization isValidJSONObject:event]) return;
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:&error];
    if (!data) return;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    btm_enqueue_json(json);
}

uint64_t btm_platform_poll(char *out, size_t cap) {
    BtmPlatformNode *node = NULL;
    pthread_mutex_lock(&g_event_mu);
    if (g_event_head) {
        node = g_event_head;
        g_event_head = node->next;
        if (!g_event_head) g_event_tail = NULL;
    }
    pthread_mutex_unlock(&g_event_mu);
    if (!node) return 0;
    size_t n = strlen(node->json);
    size_t w = btm_copy_out(node->json, n, out, cap);
    free(node->json);
    free(node);
    return (uint64_t)w;
}

/* ------------------------------------------------------------ services / open */

static NSArray<NSString *> *btm_file_paths(NSArray *urls) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (id item in urls) {
        if (![item isKindOfClass:[NSURL class]]) continue;
        NSURL *url = (NSURL *)item;
        if (url.isFileURL && url.path.length > 0) [paths addObject:url.path];
    }
    return paths;
}

static void btm_emit_files(NSArray<NSString *> *paths, NSString *app) {
    if (paths.count == 0) return;
    btm_emit(@{ @"kind": @"files", @"paths": paths, @"app": app ?: @"" });
}

@interface BtmServiceProvider : NSObject
- (void)readText:(NSPasteboard *)pboard userData:(NSString *)userData error:(NSString **)error;
- (void)readFiles:(NSPasteboard *)pboard userData:(NSString *)userData error:(NSString **)error;
@end

@implementation BtmServiceProvider
- (void)readText:(NSPasteboard *)pboard userData:(NSString *)userData error:(NSString **)error {
    (void)userData;
    (void)error;
    NSString *text = [pboard stringForType:NSPasteboardTypeString];
    if (text.length > 0) btm_emit(@{ @"kind": @"service_text", @"text": text });
}

- (void)readFiles:(NSPasteboard *)pboard userData:(NSString *)userData error:(NSString **)error {
    (void)userData;
    (void)error;
    NSArray *urls = [pboard readObjectsForClasses:@[ [NSURL class] ]
                                         options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
    NSArray<NSString *> *paths = btm_file_paths(urls ?: @[]);
    btm_emit_files(paths, @"service");
}
@end

static BtmServiceProvider *g_services = nil;

static void btm_app_open_urls(id self, SEL _cmd, NSApplication *app, NSArray *urls) {
    (void)self;
    (void)_cmd;
    (void)app;
    NSArray<NSString *> *paths = btm_file_paths(urls ?: @[]);
    btm_emit_files(paths, @"open");
}

static void btm_app_open_files(id self, SEL _cmd, NSApplication *app, NSArray *filenames) {
    (void)_cmd;
    (void)app;
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (id item in filenames ?: @[]) {
        if ([item isKindOfClass:[NSString class]]) [paths addObject:(NSString *)item];
        else if ([item isKindOfClass:[NSURL class]]) {
            NSURL *url = (NSURL *)item;
            if (url.isFileURL && url.path.length > 0) [paths addObject:url.path];
        }
    }
    (void)self;
    btm_emit_files(paths, @"open");
}

int32_t btm_platform_init(void) {
    // Called before the first window opens: create NSApp now so the Services
    // provider is in place before UiShell finishes launching the application.
    if (!NSApp) [NSApplication sharedApplication];
    Class delegateClass = NSClassFromString(@"UiAppDelegate");
    if (delegateClass) {
        class_addMethod(delegateClass, @selector(application:openURLs:), (IMP)btm_app_open_urls, "v@:@@");
        class_addMethod(delegateClass, @selector(application:openFiles:), (IMP)btm_app_open_files, "v@:@@");
    }
    if (NSApp) {
        // The app starts hidden and may switch between accessory and regular
        // activation policies. Set the bundle icon explicitly so it is ready
        // for Dock and Cmd-Tab whenever a window makes the app regular.
        NSBundle *bundle = [NSBundle mainBundle];
        NSString *iconPath = [bundle pathForResource:@"AppIcon" ofType:@"icns"];
        if (iconPath.length > 0) {
            NSImage *icon = [[NSImage alloc] initWithContentsOfFile:iconPath];
            if (icon) [NSApp setApplicationIconImage:icon];
        }
        if (!g_services) g_services = [[BtmServiceProvider alloc] init];
        [NSApp setServicesProvider:g_services];
        NSUpdateDynamicServices();
    }
    return 0;
}

bool btm_reduce_motion(void) {
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

void btm_activate_app(void) {
    if (NSApp) [NSApp activateIgnoringOtherApps:YES];
}

/* ------------------------------------------------------------ status item */

@interface BtmStatusController : NSObject
- (void)clicked:(id)sender;
- (void)statusMenuAction:(id)sender;
@end

@implementation BtmStatusController
- (void)clicked:(id)sender {
    (void)sender;
    btm_emit(@{ @"kind": @"status_click" });
}
- (void)statusMenuAction:(NSMenuItem *)sender {
    NSString *action = [sender.representedObject isKindOfClass:[NSString class]]
        ? (NSString *)sender.representedObject : @"";
    if (action.length == 0) return;
    btm_emit(@{ @"kind": @"status_action", @"action": action, @"id": @(sender.tag) });
}
@end

static NSStatusItem *g_status_item = nil;
static BtmStatusController *g_status_controller = nil;
static NSMenu *g_status_menu = nil;
static NSImage *g_status_base = nil;
static NSImage *g_status_listening = nil;
enum { BTM_STATUS_BAR_COUNT = 6, BTM_STATUS_FRAME_COUNT = 192 };
static NSImage *g_status_frames[BTM_STATUS_FRAME_COUNT] = {0};
static NSTimer *g_status_timer = nil;
static NSUInteger g_status_phase = 0;
static int32_t g_status_mode = -1;
static int32_t g_status_dim = -1;

static NSImage *btm_status_waveform(BOOL with_dot) {
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:17.0 weight:NSFontWeightSemibold];
    NSImage *base = [[NSImage imageWithSystemSymbolName:@"waveform" accessibilityDescription:@"Talk to Me"]
        imageWithSymbolConfiguration:config];
    if (!base) return nil;
    base.template = YES;
    if (!with_dot) return base;

    NSSize size = base.size;
    const CGFloat dot = 4.0;
    const CGFloat gutter = 1.1;
    NSImage *out = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [base drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        NSGraphicsContext *gc = NSGraphicsContext.currentContext;
        if (!gc) return YES;
        CGContextRef ctx = gc.CGContext;
        CGPoint center = CGPointMake(rect.size.width - dot / 2.0 - 0.5, 3.3);
        CGFloat cut = dot / 2.0 + gutter;
        CGContextSaveGState(ctx);
        CGContextSetBlendMode(ctx, kCGBlendModeClear);
        CGContextSetFillColorWithColor(ctx, NSColor.blackColor.CGColor);
        CGContextFillEllipseInRect(ctx, CGRectMake(center.x - cut, center.y - cut, cut * 2.0, cut * 2.0));
        CGContextRestoreGState(ctx);
        [NSColor.blackColor setFill];
        NSRect dotRect = NSMakeRect(center.x - dot / 2.0, center.y - dot / 2.0, dot, dot);
        [[NSBezierPath bezierPathWithOvalInRect:dotRect] fill];
        return YES;
    }];
    out.template = YES;
    return out;
}

typedef struct {
    NSUInteger frame;
    CGFloat min_level;
    CGFloat max_level;
} BtmStatusKeyframe;

// At 30 ms per frame, a burst rises in four frames and decays back to a
// mid-level range. Two brief dips sit below that range.
static const BtmStatusKeyframe btm_status_keyframes[] = {
    {   2, 0.44, 0.94 }, {  14, 0.15, 0.38 },
    {  18, 0.40, 0.82 }, {  38, 0.15, 0.38 },
    {  42, 0.45, 0.98 }, {  60, 0.15, 0.38 },
    {  64, 0.02, 0.07 }, {  68, 0.15, 0.38 },
    {  72, 0.39, 0.72 }, {  82, 0.15, 0.38 },
    {  86, 0.43, 0.88 }, { 104, 0.15, 0.38 },
    { 108, 0.45, 0.96 }, { 128, 0.15, 0.38 },
    { 132, 0.02, 0.07 }, { 136, 0.15, 0.38 },
    { 140, 0.40, 0.81 }, { 160, 0.15, 0.38 },
    { 164, 0.45, 0.98 }, { 174, 0.15, 0.38 },
    { 178, 0.39, 0.75 }, { 190, 0.15, 0.38 },
};

static CGFloat btm_status_bar_target(BtmStatusKeyframe keyframe, NSUInteger bar) {
    // Each bar gets a repeatable target within this keyframe's range.
    uint32_t value = (uint32_t)(keyframe.frame * BTM_STATUS_BAR_COUNT + bar + 1);
    value = (value ^ (value >> 16)) * 0x45d9f3bu;
    value = (value ^ (value >> 16)) * 0x45d9f3bu;
    value ^= value >> 16;
    const CGFloat sample = (CGFloat)(value & 0xffffu) / 65535.0;
    return keyframe.min_level + (keyframe.max_level - keyframe.min_level) * sample;
}

static CGFloat btm_status_bar_level(NSUInteger phase, NSUInteger bar) {
    const NSUInteger count = sizeof(btm_status_keyframes) / sizeof(btm_status_keyframes[0]);
    // Stagger arrivals so adjacent bars have distinct timing.
    phase = (phase + BTM_STATUS_FRAME_COUNT - bar % 3) % BTM_STATUS_FRAME_COUNT;
    NSUInteger next = 0;
    while (next < count && btm_status_keyframes[next].frame <= phase) next++;
    const BtmStatusKeyframe from = btm_status_keyframes[(next + count - 1) % count];
    const BtmStatusKeyframe to = btm_status_keyframes[next % count];
    const NSUInteger elapsed = (phase + BTM_STATUS_FRAME_COUNT - from.frame) % BTM_STATUS_FRAME_COUNT;
    const NSUInteger duration = (to.frame + BTM_STATUS_FRAME_COUNT - from.frame) % BTM_STATUS_FRAME_COUNT;
    const CGFloat t = (CGFloat)elapsed / (CGFloat)duration;
    // Smoothstep eases both ends and stays between these two fixed targets.
    const CGFloat progress = t * t * (3.0 - 2.0 * t);
    const CGFloat start = btm_status_bar_target(from, bar);
    const CGFloat end = btm_status_bar_target(to, bar);
    return start + (end - start) * progress;
}

static NSImage *btm_status_animated_frame(NSUInteger phase) {
    static const CGFloat xs[BTM_STATUS_BAR_COUNT] = { 2.125, 5.0, 7.875, 10.75, 13.625, 16.625 };
    static const CGFloat hs[BTM_STATUS_BAR_COUNT] = { 4.625, 11.625, 17.875, 9.375, 14.375, 6.25 };
    static const CGFloat ws[BTM_STATUS_BAR_COUNT] = { 1.5, 1.5, 1.625, 1.625, 1.625, 1.5 };
    NSImage *out = [NSImage imageWithSize:NSMakeSize(21.0, 21.0) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        [NSColor.blackColor setFill];
        for (NSUInteger i = 0; i < BTM_STATUS_BAR_COUNT; i++) {
            const CGFloat min_height = ws[i] + 0.055 * hs[i];
            const CGFloat level = btm_status_bar_level(phase, i);
            const CGFloat h = min_height + (hs[i] - min_height) * level;
            const CGFloat y = 10.5 - h * 0.5;
            const CGFloat r = ws[i] * 0.5;
            NSBezierPath *bar = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(xs[i], y, ws[i], h)
                                                                 xRadius:r
                                                                 yRadius:r];
            [bar fill];
        }
        return YES;
    }];
    out.template = YES;
    return out;
}

static void btm_status_ensure_frames(void) {
    if (g_status_frames[0]) return;
    for (NSUInteger i = 0; i < BTM_STATUS_FRAME_COUNT; i++) {
        g_status_frames[i] = btm_status_animated_frame(i);
    }
}

static void btm_status_start_timer(void) {
    if (g_status_timer) return;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.03 repeats:YES block:^(NSTimer *t) {
        (void)t;
        if (!g_status_item || g_status_mode != 1u) return;
        g_status_phase = (g_status_phase + 1u) % BTM_STATUS_FRAME_COUNT;
        NSStatusBarButton *button = g_status_item.button;
        if (button && g_status_frames[g_status_phase]) button.image = g_status_frames[g_status_phase];
    }];
    g_status_timer = timer;
    [[NSRunLoop mainRunLoop] addTimer:g_status_timer forMode:NSRunLoopCommonModes];
}

static void btm_status_stop_timer(void) {
    if (!g_status_timer) return;
    [g_status_timer invalidate];
    g_status_timer = nil;
    g_status_phase = 0;
}

static void btm_status_apply(void) {
    if (!g_status_item) return;
    NSStatusBarButton *button = g_status_item.button;
    if (!button) return;
    if (!g_status_base) g_status_base = btm_status_waveform(NO);
    if (!g_status_listening) g_status_listening = btm_status_waveform(YES);
    if (g_status_mode == 1) {
        btm_status_ensure_frames();
        button.image = g_status_frames[g_status_phase];
        btm_status_start_timer();
    } else {
        btm_status_stop_timer();
        button.image = g_status_mode == 2 ? g_status_listening : g_status_base;
    }
    button.alphaValue = g_status_dim > 0 ? 0.5 : 1.0;
    [button setNeedsDisplay:YES];
}

int32_t btm_status_init(void) {
    if (g_status_item) return 0;
    if (!NSApp) return -1;
    if (!g_status_controller) g_status_controller = [[BtmStatusController alloc] init];
    if (!g_status_menu) {
        g_status_menu = [[NSMenu alloc] initWithTitle:@""];
        g_status_menu.autoenablesItems = NO;
    }
    // New status items default to the far left, where macOS parks them under
    // the notch as soon as the orange microphone indicator appears. Seed a
    // right-side slot once; Command-drag still wins because existing values
    // are left untouched.
    NSString *preferred_key = @"NSStatusItem Preferred Position Item-0";
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:preferred_key] == nil) {
        [defaults setDouble:1000.0 forKey:preferred_key];
    }
    g_status_item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    if (!g_status_item) return -2;
    NSStatusBarButton *button = g_status_item.button;
    if (!button) return -3;
    button.imagePosition = NSImageOnly;
    button.toolTip = @"Talk to Me";
    g_status_item.menu = g_status_menu;
    g_status_mode = 2;
    g_status_dim = 0;
    btm_status_apply();
    g_status_mode = -1;
    dispatch_async(dispatch_get_main_queue(), ^{
        btm_status_apply();
    });
    return 0;
}

void btm_status_set(int32_t mode, int32_t dim) {
    if (mode == g_status_mode && dim == g_status_dim) return;
    g_status_mode = mode;
    g_status_dim = dim;
    btm_status_apply();
}

static void btm_status_menu_add_items(NSMenu *menu, NSArray *items) {
    for (id entry in items) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *info = (NSDictionary *)entry;
        NSNumber *separator = [info[@"separator"] isKindOfClass:[NSNumber class]] ? info[@"separator"] : nil;
        if (separator && separator.boolValue) {
            [menu addItem:[NSMenuItem separatorItem]];
            continue;
        }
        NSString *label = [info[@"label"] isKindOfClass:[NSString class]] ? info[@"label"] : @"";
        if (label.length == 0) continue;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:label action:nil keyEquivalent:@""];
        NSNumber *ident = [info[@"id"] isKindOfClass:[NSNumber class]] ? info[@"id"] : nil;
        item.tag = ident ? (NSInteger)ident.unsignedLongLongValue : 0;
        NSNumber *enabled = [info[@"enabled"] isKindOfClass:[NSNumber class]] ? info[@"enabled"] : nil;
        item.enabled = enabled ? enabled.boolValue : YES;
        NSArray *children = [info[@"children"] isKindOfClass:[NSArray class]] ? info[@"children"] : @[];
        if (children.count > 0) {
            NSMenu *submenu = [[NSMenu alloc] initWithTitle:label];
            submenu.autoenablesItems = NO;
            btm_status_menu_add_items(submenu, children);
            item.submenu = submenu;
        } else {
            NSString *action = [info[@"action"] isKindOfClass:[NSString class]] ? info[@"action"] : @"";
            if (action.length > 0) {
                item.target = g_status_controller;
                item.action = @selector(statusMenuAction:);
                item.representedObject = action;
            }
        }
        [menu addItem:item];
    }
}

int32_t btm_status_menu_set(const char *json, size_t len) {
    if (!NSApp || !json || len == 0) return -1;
    NSError *error = nil;
    NSData *data = [NSData dataWithBytes:json length:len];
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (![root isKindOfClass:[NSDictionary class]]) return -2;
    NSArray *items = ((NSDictionary *)root)[@"items"];
    if (![items isKindOfClass:[NSArray class]]) return -2;
    if (!g_status_controller) g_status_controller = [[BtmStatusController alloc] init];
    if (!g_status_menu) {
        g_status_menu = [[NSMenu alloc] initWithTitle:@""];
        g_status_menu.autoenablesItems = NO;
    }
    [g_status_menu removeAllItems];
    btm_status_menu_add_items(g_status_menu, items);
    if (g_status_item && g_status_item.menu != g_status_menu) g_status_item.menu = g_status_menu;
    return 0;
}

void btm_status_menu_show(void) {
    if (!NSApp || !g_status_item || !g_status_menu) return;
    if (!g_status_item.button) return;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [g_status_item popUpStatusItemMenu:g_status_menu];
#pragma clang diagnostic pop
}

int64_t btm_app_binary_path(const char *bundle_id, size_t bundle_id_len,
                            const char *executable, size_t executable_len,
                            char *out, size_t cap) {
    if (out && cap) out[0] = '\0';
    NSString *bid = btm_nsstring(bundle_id, bundle_id_len);
    NSString *exe = btm_nsstring(executable, executable_len);
    if (bid.length == 0 || exe.length == 0) return -1;
    NSURL *app = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:bid];
    if (!app) return -1;
    NSString *path = [[app.path stringByAppendingPathComponent:@"Contents/Resources/app/bin"]
        stringByAppendingPathComponent:exe];
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:path]) return -1;
    size_t n = strlen(path.UTF8String);
    if (n + 1 > cap) return -1;
    memcpy(out, path.UTF8String, n + 1);
    return (int64_t)n;
}

/* ------------------------------------------------------------ hotkeys */

#define BTM_HOTKEY_MAX 32
static EventHandlerRef g_hotkey_handler = NULL;
static EventHotKeyRef g_hotkey_refs[BTM_HOTKEY_MAX + 1] = {0};
static id g_record_monitor = nil;
static BOOL g_hotkey_recording = NO;

static OSStatus btm_hotkey_event(EventHandlerCallRef next, EventRef event, void *user) {
    (void)next;
    (void)user;
    EventHotKeyID hk;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID,
                          NULL, sizeof(hk), NULL, &hk) == noErr) {
        btm_emit(@{ @"kind": @"hotkey", @"id": @(hk.id) });
    }
    return noErr;
}

int32_t btm_hotkeys_init(void) {
    if (g_hotkey_handler) return 0;
    EventTypeSpec spec = { kEventClassKeyboard, kEventHotKeyPressed };
    OSStatus st = InstallApplicationEventHandler(&btm_hotkey_event, 1, &spec, NULL, &g_hotkey_handler);
    return st == noErr ? 0 : -1;
}

static UInt32 btm_carbon_mods(uint32_t mods) {
    UInt32 out = 0;
    if (mods & 1u) out |= cmdKey;
    if (mods & 2u) out |= shiftKey;
    if (mods & 4u) out |= optionKey;
    if (mods & 8u) out |= controlKey;
    return out;
}

int32_t btm_hotkey_register(int32_t id, uint32_t keycode, uint32_t mods) {
    if (id < 1 || id > BTM_HOTKEY_MAX) return -1;
    if (g_hotkey_refs[id]) {
        UnregisterEventHotKey(g_hotkey_refs[id]);
        g_hotkey_refs[id] = NULL;
    }
    if (keycode == 0xFFFFu || keycode > 0xFFFFu) return 1;
    EventHotKeyID hk = { .signature = 'BlHk', .id = (UInt32)id };
    OSStatus st = RegisterEventHotKey((UInt32)keycode, btm_carbon_mods(mods), hk,
                                      GetApplicationEventTarget(), 0, &g_hotkey_refs[id]);
    if (st != noErr) {
        g_hotkey_refs[id] = NULL;
        return 0;
    }
    return 1;
}

void btm_hotkey_unregister(int32_t id) {
    if (id < 1 || id > BTM_HOTKEY_MAX) return;
    if (g_hotkey_refs[id]) {
        UnregisterEventHotKey(g_hotkey_refs[id]);
        g_hotkey_refs[id] = NULL;
    }
}

static NSString *btm_swift_shortcut_name(int32_t hid) {
    switch (hid) {
        case 1: return @"togglePause";
        case 2: return @"stopSpeaking";
        case 3: return @"skipItem";
        case 4: return @"readClipboard";
        case 5: return @"readSelection";
        case 7: return @"readLastReport";
        default: return nil;
    }
}

/* Import shortcuts saved by the previous Swift/KeyboardShortcuts app on first use. */
static bool btm_swift_shortcut_get(int32_t hid, uint32_t *keycode, uint32_t *mods) {
    NSString *name = btm_swift_shortcut_name(hid);
    if (!name) return false;
    NSString *key = [@"KeyboardShortcuts_" stringByAppendingString:name];
    id raw = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    if (![raw isKindOfClass:[NSString class]]) return false;
    NSData *data = [(NSString *)raw dataUsingEncoding:NSUTF8StringEncoding];
    id obj = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![obj isKindOfClass:[NSDictionary class]]) return false;
    id kc = ((NSDictionary *)obj)[@"carbonKeyCode"];
    id cm = ((NSDictionary *)obj)[@"carbonModifiers"];
    if (![kc isKindOfClass:[NSNumber class]] || ![cm isKindOfClass:[NSNumber class]]) return false;
    uint64_t carbon = [(NSNumber *)cm unsignedLongLongValue];
    uint32_t mapped = 0;
    if (carbon & cmdKey) mapped |= 1u;
    if (carbon & shiftKey) mapped |= 2u;
    if (carbon & optionKey) mapped |= 4u;
    if (carbon & controlKey) mapped |= 8u;
    *keycode = [(NSNumber *)kc unsignedIntValue] & 0xFFFFu;
    *mods = mapped;
    return true;
}

int64_t btm_hotkey_pref_get(int32_t id) {
    NSString *key = [NSString stringWithFormat:@"blood.hotkey.%d", id];
    NSNumber *stored = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    if (stored) return (int64_t)[stored longLongValue];
    uint32_t keycode = 0, mods = 0;
    if (btm_swift_shortcut_get(id, &keycode, &mods)) {
        return (int64_t)(((uint64_t)(mods & 0xFFFFu) << 16) | (uint64_t)(keycode & 0xFFFFu));
    }
    return -1;
}

void btm_hotkey_pref_set(int32_t id, uint32_t keycode, uint32_t mods) {
    NSString *key = [NSString stringWithFormat:@"blood.hotkey.%d", id];
    uint64_t packed = ((uint64_t)(mods & 0xFFFFu) << 16) | (uint64_t)(keycode & 0xFFFFu);
    [[NSUserDefaults standardUserDefaults] setObject:@((long long)packed) forKey:key];
}

@interface BtmKeyCaptureWindow : NSWindow
@property (nonatomic, copy) void (^onKey)(NSEvent *event);
@end

@implementation BtmKeyCaptureWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)keyDown:(NSEvent *)event {
    void (^cb)(NSEvent *) = self.onKey;
    if (!cb) return;
    self.onKey = nil;
    cb(event);
}
- (void)cancelOperation:(id)sender {
    (void)sender;
    void (^cb)(NSEvent *) = self.onKey;
    if (!cb) return;
    self.onKey = nil;
    cb(nil);
}
@end

static BtmKeyCaptureWindow *g_capture_window = nil;
static __weak NSWindow *g_prev_key_window = nil;

void btm_hotkey_record_stop(void) {
    BtmKeyCaptureWindow *win = g_capture_window;
    g_capture_window = nil;
    if (win) {
        win.onKey = nil;
        [win orderOut:nil];
    }
    if (NSApp) [NSApp activateIgnoringOtherApps:YES];
    if (g_prev_key_window) {
        [g_prev_key_window makeKeyAndOrderFront:nil];
        g_prev_key_window = nil;
    }
}

static void btm_handle_record_event(NSEvent *event) {
    if (!event) {
        btm_hotkey_record_stop();
        btm_emit(@{ @"kind": @"hotkey_recorded", @"cancelled": @YES });
        return;
    }
    uint32_t keycode = (uint32_t)event.keyCode;
    if (keycode == 53u) {
        btm_hotkey_record_stop();
        btm_emit(@{ @"kind": @"hotkey_recorded", @"cancelled": @YES });
        return;
    }
    if (keycode == 51u || keycode == 117u) {
        btm_hotkey_record_stop();
        btm_emit(@{ @"kind": @"hotkey_recorded", @"cleared": @YES });
        return;
    }
    NSEventModifierFlags f = event.modifierFlags;
    uint32_t mods = 0;
    if (f & NSEventModifierFlagCommand) mods |= 1u;
    if (f & NSEventModifierFlagShift) mods |= 2u;
    if (f & NSEventModifierFlagOption) mods |= 4u;
    if (f & NSEventModifierFlagControl) mods |= 8u;
    btm_hotkey_record_stop();
    btm_emit(@{ @"kind": @"hotkey_recorded", @"keycode": @(keycode), @"mods": @(mods) });
}

void btm_hotkey_record_start(void) {
    btm_hotkey_record_stop();
    if (!NSApp) return;
    g_prev_key_window = [NSApp keyWindow];
    if (!g_capture_window) {
        BtmKeyCaptureWindow *win = [[BtmKeyCaptureWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 1.0, 1.0)
                                                                         styleMask:NSWindowStyleMaskBorderless
                                                                           backing:NSBackingStoreBuffered
                                                                             defer:NO];
        win.opaque = NO;
        win.backgroundColor = NSColor.clearColor;
        win.hasShadow = NO;
        win.level = NSFloatingWindowLevel;
        win.ignoresMouseEvents = YES;
        win.releasedWhenClosed = NO;
        win.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary;
        g_capture_window = win;
    }
    g_capture_window.onKey = ^(NSEvent *event) {
        btm_handle_record_event(event);
    };
    [NSApp activateIgnoringOtherApps:YES];
    [g_capture_window makeKeyAndOrderFront:nil];
}

static NSString *btm_key_name(uint32_t code) {
    switch (code) {
        case 0: return @"A"; case 1: return @"S"; case 2: return @"D"; case 3: return @"F";
        case 4: return @"H"; case 5: return @"G"; case 6: return @"Z"; case 7: return @"X";
        case 8: return @"C"; case 9: return @"V"; case 11: return @"B"; case 12: return @"Q";
        case 13: return @"W"; case 14: return @"E"; case 15: return @"R"; case 16: return @"Y";
        case 17: return @"T"; case 18: return @"1"; case 19: return @"2"; case 20: return @"3";
        case 21: return @"4"; case 22: return @"6"; case 23: return @"5"; case 24: return @"=";
        case 25: return @"9"; case 26: return @"7"; case 27: return @"-"; case 28: return @"8";
        case 29: return @"0"; case 30: return @"]"; case 31: return @"O"; case 32: return @"U";
        case 33: return @"["; case 34: return @"I"; case 35: return @"P"; case 36: return @"↩";
        case 37: return @"L"; case 38: return @"J"; case 39: return @"'"; case 40: return @"K";
        case 41: return @";"; case 42: return @"\\"; case 43: return @","; case 44: return @"/";
        case 45: return @"N"; case 46: return @"M"; case 47: return @"."; case 48: return @"⇥";
        case 49: return @"Space"; case 50: return @"`"; case 51: return @"⌫"; case 53: return @"⎋";
        case 96: return @"F5"; case 97: return @"F6"; case 98: return @"F7"; case 99: return @"F3";
        case 100: return @"F8"; case 101: return @"F9"; case 102: return @"F10"; case 103: return @"F11";
        case 109: return @"F10"; case 111: return @"F12"; case 115: return @"↖"; case 116: return @"⇞";
        case 117: return @"⌦"; case 118: return @"F4"; case 119: return @"↘"; case 120: return @"F2";
        case 121: return @"⇟"; case 122: return @"F1"; case 123: return @"←"; case 124: return @"→";
        case 125: return @"↓"; case 126: return @"↑"; default: break;
    }
    return [NSString stringWithFormat:@"Key %u", code];
}

int64_t btm_hotkey_label(int32_t keycode, uint32_t mods, char *out, size_t cap) {
    if (out && cap) out[0] = '\0';
    if (keycode < 0 || keycode == 0xFFFF) {
        const char *unset = "Not set";
        size_t n = strlen(unset);
        if (n + 1 > cap) return -1;
        memcpy(out, unset, n + 1);
        return (int64_t)n;
    }
    NSMutableString *label = [NSMutableString string];
    if (mods & 8u) [label appendString:@"⌃"];
    if (mods & 4u) [label appendString:@"⌥"];
    if (mods & 2u) [label appendString:@"⇧"];
    if (mods & 1u) [label appendString:@"⌘"];
    [label appendString:btm_key_name((uint32_t)keycode)];
    size_t n = strlen(label.UTF8String);
    if (n + 1 > cap) return -1;
    memcpy(out, label.UTF8String, n + 1);
    return (int64_t)n;
}

/* ------------------------------------------------------------ async commands */

int32_t btm_run_command_async(int32_t tag, const char *argv_data, size_t argv_len) {
    if (!argv_data || argv_len == 0) return -1;
    NSMutableArray<NSString *> *argv = [NSMutableArray array];
    size_t start = 0;
    while (start < argv_len) {
        size_t end = start;
        while (end < argv_len && argv_data[end] != '\0') end++;
        if (end > start) {
            NSString *part = [[NSString alloc] initWithBytes:argv_data + start
                                                      length:(NSUInteger)(end - start)
                                                    encoding:NSUTF8StringEncoding];
            if (!part) return -2;
            [argv addObject:part];
        }
        if (end >= argv_len) break;
        start = end + 1;
    }
    if (argv.count == 0) return -3;
    NSString *program = argv[0];
    NSArray<NSString *> *args = [argv subarrayWithRange:NSMakeRange(1, argv.count - 1)];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSTask *task = [[NSTask alloc] init];
            task.executableURL = [NSURL fileURLWithPath:program];
            task.arguments = args;
            NSPipe *outPipe = [NSPipe pipe];
            NSPipe *errPipe = [NSPipe pipe];
            task.standardOutput = outPipe;
            task.standardError = errPipe;
            NSError *launchErr = nil;
            NSString *outText = @"";
            NSString *errText = @"";
            int32_t status = 0;
            if (![task launchAndReturnError:&launchErr]) {
                status = 127;
                errText = launchErr.localizedDescription ?: @"Could not launch command";
            } else {
                NSData *outData = [outPipe.fileHandleForReading readDataToEndOfFile];
                NSData *errData = [errPipe.fileHandleForReading readDataToEndOfFile];
                [task waitUntilExit];
                status = task.terminationStatus;
                outText = [[NSString alloc] initWithData:outData encoding:NSUTF8StringEncoding] ?: @"";
                errText = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"";
                if (outText.length > 65536) outText = [outText substringToIndex:65536];
                if (errText.length > 65536) errText = [errText substringToIndex:65536];
            }
            btm_emit(@{ @"kind": @"command_done", @"tag": @(tag), @"status": @(status),
                         @"stdout": outText, @"stderr": errText });
        }
    });
    return 0;
}

/* ------------------------------------------------------------ permissions */

int32_t btm_permission_accessibility(int32_t prompt) {
    NSDictionary *options = @{ (__bridge NSString *)kAXTrustedCheckOptionPrompt: @(prompt != 0) };
    return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options) ? 1 : 0;
}

int32_t btm_permission_finder(int32_t ask) {
    NSAppleEventDescriptor *target = [NSAppleEventDescriptor descriptorWithBundleIdentifier:@"com.apple.finder"];
    if (!target) return 4;
    OSStatus status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask != 0);
    if (status == noErr) return 0;
    if (status == -1743) return 1; /* errAEEventNotPermitted */
    if (status == -600) return 3; /* procNotFound */
    return 2;
}

int32_t btm_request_speech_permissions(void) {
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
        (void)granted;
        dispatch_async(dispatch_get_main_queue(), ^{
            btm_emit(@{ @"kind": @"permissions_changed" });
        });
    }];
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
        (void)status;
        dispatch_async(dispatch_get_main_queue(), ^{
            btm_emit(@{ @"kind": @"permissions_changed" });
        });
    }];
    return 0;
}

int32_t btm_permission_mic(void) {
    return (int32_t)[AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
}

int32_t btm_permission_speech(void) {
    return (int32_t)[SFSpeechRecognizer authorizationStatus];
}

int32_t btm_open_system_settings(const char *anchor, size_t anchor_len) {
    NSString *a = btm_nsstring(anchor, anchor_len);
    if (a.length == 0) return 0;
    NSString *urlString = [@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:a];
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return 0;
    return [[NSWorkspace sharedWorkspace] openURL:url] ? 1 : 0;
}

int32_t btm_launch_at_login_status(void) {
    if (@available(macOS 13.0, *)) {
        return [SMAppService mainAppService].status == SMAppServiceStatusEnabled ? 1 : 0;
    }
    return 0;
}

int32_t btm_set_launch_at_login(int32_t on, char *err, size_t err_cap) {
    if (err && err_cap) err[0] = '\0';
    if (@available(macOS 13.0, *)) {
        NSError *error = nil;
        BOOL ok;
        if (on) ok = [[SMAppService mainAppService] registerAndReturnError:&error];
        else ok = [[SMAppService mainAppService] unregisterAndReturnError:&error];
        if (ok) return 0;
        if (error && err && err_cap) btm_copy_out(error.localizedDescription.UTF8String,
                                                  strlen(error.localizedDescription.UTF8String), err, err_cap);
        return 1;
    }
    return 1;
}

/* ------------------------------------------------------------ selection */

static NSString *btm_front_app_name(void) {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    return front.localizedName ?: @"";
}

static BOOL btm_front_is_finder(void) {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    return [front.bundleIdentifier isEqualToString:@"com.apple.finder"];
}

static NSArray<NSString *> *btm_finder_selection(void) {
    NSString *source =
        @"tell application \"Finder\"\n"
         "set out to \"\"\n"
         "repeat with f in (get selection as alias list)\n"
         "set out to out & POSIX path of f & linefeed\n"
         "end repeat\n"
         "return out\n"
         "end tell";
    NSAppleScript *script = [[NSAppleScript alloc] initWithSource:source];
    NSDictionary *error = nil;
    NSAppleEventDescriptor *result = [script executeAndReturnError:&error];
    NSString *text = result.stringValue;
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        if (line.length > 0) [paths addObject:line];
    }
    return paths;
}

static BOOL btm_prefers_copy(NSRunningApplication *app) {
    if (!app.bundleURL) return NO;
    NSString *electron = [app.bundleURL.path stringByAppendingPathComponent:@"Contents/Frameworks/Electron Framework.framework"];
    return [[NSFileManager defaultManager] fileExistsAtPath:electron];
}

static NSString *btm_ax_selected_text(void) {
    AXUIElementRef system = AXUIElementCreateSystemWide();
    CFTypeRef focused = NULL;
    if (AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute, &focused) != kAXErrorSuccess || !focused) {
        if (system) CFRelease(system);
        return nil;
    }
    CFTypeRef value = NULL;
    NSString *out = nil;
    if (AXUIElementCopyAttributeValue((AXUIElementRef)focused, kAXSelectedTextAttribute, &value) == kAXErrorSuccess && value) {
        if (CFGetTypeID(value) == CFStringGetTypeID()) out = [(__bridge NSString *)value copy];
        CFRelease(value);
    }
    CFRelease(focused);
    CFRelease(system);
    return out;
}

static NSArray<NSDictionary<NSString *, NSData *> *> *btm_save_pasteboard(NSPasteboard *pb) {
    NSMutableArray<NSDictionary<NSString *, NSData *> *> *saved = [NSMutableArray array];
    for (NSPasteboardItem *item in pb.pasteboardItems ?: @[]) {
        NSMutableDictionary<NSString *, NSData *> *entry = [NSMutableDictionary dictionary];
        for (NSPasteboardType type in item.types) {
            NSData *data = [item dataForType:type];
            if (data) entry[type] = data;
        }
        [saved addObject:entry];
    }
    return saved;
}

static void btm_restore_pasteboard(NSPasteboard *pb, NSArray<NSDictionary<NSString *, NSData *> *> *saved) {
    [pb clearContents];
    NSMutableArray<NSPasteboardItem *> *items = [NSMutableArray array];
    for (NSDictionary<NSString *, NSData *> *entry in saved) {
        NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
        for (NSString *type in entry) [item setData:entry[type] forType:type];
        [items addObject:item];
    }
    if (items.count > 0) [pb writeObjects:items];
}

static NSString *btm_copy_selection(void) {
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    NSArray<NSDictionary<NSString *, NSData *> *> *saved = btm_save_pasteboard(pb);
    NSInteger before = pb.changeCount;
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateCombinedSessionState);
    CGEventRef down = CGEventCreateKeyboardEvent(source, (CGKeyCode)8, true);
    CGEventRef up = CGEventCreateKeyboardEvent(source, (CGKeyCode)8, false);
    if (down) {
        CGEventSetFlags(down, kCGEventFlagMaskCommand);
        CGEventPost(kCGHIDEventTap, down);
        CFRelease(down);
    }
    if (up) {
        CGEventSetFlags(up, kCGEventFlagMaskCommand);
        CGEventPost(kCGHIDEventTap, up);
        CFRelease(up);
    }
    if (source) CFRelease(source);
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:0.6];
    while (pb.changeCount == before && [deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    NSString *text = pb.changeCount != before ? [pb stringForType:NSPasteboardTypeString] : nil;
    btm_restore_pasteboard(pb, saved);
    return text;
}

/* Returns result JSON bytes copied into out, or 0 when the buffer is too small. */
size_t btm_read_selection(char *out, size_t cap) {
    if (out && cap) out[0] = '\0';
    NSDictionary *event = nil;
    if (btm_front_is_finder()) {
        NSArray<NSString *> *files = btm_finder_selection();
        if (files.count > 0) {
            event = @{ @"kind": @"selection", @"mode": @"files", @"files": files, @"app": @"Finder" };
        }
    }
    if (!event) {
        if (!btm_permission_accessibility(1)) {
            event = @{ @"kind": @"selection_none", @"reason": @"accessibility", @"app": btm_front_app_name() };
        } else {
            NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
            NSString *appName = front.localizedName ?: @"";
            NSString *text = nil;
            if (btm_prefers_copy(front)) {
                text = btm_copy_selection();
                if (text.length == 0) text = btm_ax_selected_text();
            } else {
                text = btm_ax_selected_text();
                if (text.length == 0) text = btm_copy_selection();
            }
            if (text.length > 300000) text = [text substringToIndex:300000];
            if (text.length > 0) {
                event = @{ @"kind": @"selection", @"mode": @"text", @"text": text, @"app": appName };
            } else if (text != nil) {
                event = @{ @"kind": @"selection_none", @"reason": @"empty", @"app": appName };
            } else {
                event = @{ @"kind": @"selection_none", @"reason": @"empty", @"app": appName };
            }
        }
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    if (!data || data.length + 1 > cap) return 0;
    memcpy(out, data.bytes, data.length);
    out[data.length] = '\0';
    return data.length;
}

/* ------------------------------------------------------------ resources */

int64_t btm_resource_path(const char *name, size_t name_len, char *out, size_t cap) {
    if (out && cap) out[0] = '\0';
    NSString *relative = btm_nsstring(name, name_len);
    if (relative.length == 0) return -1;
    NSURL *resources = [NSBundle mainBundle].resourceURL;
    if (!resources) return -1;
    NSString *root = resources.path;
    NSString *path = [root stringByAppendingPathComponent:relative];
    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir]) return -1;
    size_t n = strlen(path.UTF8String);
    if (n + 1 > cap) return -1;
    memcpy(out, path.UTF8String, n + 1);
    return (int64_t)n;
}

/* ------------------------------------------------------------ speech */

static NSString *btm_answer_match(NSString *heard, NSArray<NSString *> *yes, NSArray<NSString *> *no) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *p in [heard.lowercaseString componentsSeparatedByCharactersInSet:
                         [[NSCharacterSet letterCharacterSet] invertedSet]]) {
        if (p.length > 0) [parts addObject:p];
    }
    NSString *normalized = [NSString stringWithFormat:@" %@ ", [parts componentsJoinedByString:@" "]];
    for (NSString *phrase in no) {
        NSString *p = [phrase.lowercaseString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (p.length > 0 && [normalized containsString:[NSString stringWithFormat:@" %@ ", p]]) return @"no";
    }
    for (NSString *phrase in yes) {
        NSString *p = [phrase.lowercaseString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (p.length > 0 && [normalized containsString:[NSString stringWithFormat:@" %@ ", p]]) return @"yes";
    }
    return nil;
}

static AVAudioEngine *g_engine = nil;
static SFSpeechAudioBufferRecognitionRequest *g_request = nil;
static SFSpeechRecognitionTask *g_task = nil;
static NSUInteger g_generation = 0;
static BOOL g_active = NO;
static BOOL g_recording = NO;
static NSMutableData *g_pcm = nil;
static NSLock *g_pcm_lock = nil;

static void btm_stop_audio(void) {
    g_active = NO;
    g_generation += 1;
    AVAudioEngine *engine = g_engine;
    g_engine = nil;
    if (engine) {
        [engine.inputNode removeTapOnBus:0];
        if (engine.isRunning) [engine stop];
    }
    SFSpeechRecognitionTask *task = g_task;
    g_task = nil;
    if (task) [task cancel];
    SFSpeechAudioBufferRecognitionRequest *request = g_request;
    g_request = nil;
    if (request) [request endAudio];
    g_recording = NO;
}

void btm_listen_stop(void) {
    btm_stop_audio();
}

static void btm_parse_list(NSString *joined, NSArray<NSString *> **out) {
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    for (NSString *part in [joined componentsSeparatedByString:@","]) {
        NSString *p = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (p.length > 0) [list addObject:p];
    }
    *out = list;
}

int32_t btm_start_apple_listen(int32_t seconds, const char *yes, size_t yes_len, const char *no, size_t no_len) {
    btm_stop_audio();
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized ||
        [SFSpeechRecognizer authorizationStatus] != SFSpeechRecognizerAuthorizationStatusAuthorized) {
        btm_emit(@{ @"kind": @"listen_failed", @"reason": @"permissions" });
        return -1;
    }
    SFSpeechRecognizer *recognizer = [[SFSpeechRecognizer alloc] initWithLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en-US"]];
    if (!recognizer.isAvailable || !recognizer.supportsOnDeviceRecognition) {
        btm_emit(@{ @"kind": @"listen_failed", @"reason": @"unavailable" });
        return -2;
    }
    NSArray<NSString *> *yesList = nil;
    NSArray<NSString *> *noList = nil;
    btm_parse_list(btm_nsstring(yes, yes_len), &yesList);
    btm_parse_list(btm_nsstring(no, no_len), &noList);

    g_request = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
    g_request.requiresOnDeviceRecognition = YES;
    g_request.shouldReportPartialResults = YES;
    g_request.contextualStrings = [yesList arrayByAddingObjectsFromArray:noList];
    g_request.taskHint = SFSpeechRecognitionTaskHintConfirmation;

    g_engine = [[AVAudioEngine alloc] init];
    AVAudioInputNode *input = g_engine.inputNode;
    AVAudioFormat *format = [input outputFormatForBus:0];
    if (!format || format.channelCount == 0 || format.sampleRate <= 0) {
        btm_stop_audio();
        btm_emit(@{ @"kind": @"listen_failed", @"reason": @"microphone" });
        return -3;
    }
    [input removeTapOnBus:0];
    SFSpeechAudioBufferRecognitionRequest *request = g_request;
    [input installTapOnBus:0 bufferSize:1024 format:format block:^(AVAudioPCMBuffer *buf, AVAudioTime *when) {
        (void)when;
        [request appendAudioPCMBuffer:buf];
    }];
    [g_engine prepare];
    NSError *error = nil;
    if (![g_engine startAndReturnError:&error]) {
        btm_stop_audio();
        btm_emit(@{ @"kind": @"listen_failed", @"reason": @"microphone" });
        return -4;
    }
    g_active = YES;
    g_recording = NO;
    NSUInteger generation = g_generation;
    __block BOOL answered = NO;
    g_task = [recognizer recognitionTaskWithRequest:g_request resultHandler:^(SFSpeechRecognitionResult *result, NSError *err) {
        (void)err;
        if (!result || generation != g_generation || answered) return;
        NSString *heard = result.bestTranscription.formattedString;
        NSString *verdict = btm_answer_match(heard, yesList, noList);
        if (!verdict) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != g_generation || answered) return;
            answered = YES;
            btm_stop_audio();
            btm_emit(@{ @"kind": @"speech_answer", @"yes": @([verdict isEqualToString:@"yes"]) });
        });
    }];
    NSTimeInterval delay = seconds > 0 ? (NSTimeInterval)seconds : 4.0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation != g_generation || !g_active) return;
        BOOL wasRecording = g_recording;
        btm_stop_audio();
        if (wasRecording) btm_emit(@{ @"kind": @"record_done" });
        else btm_emit(@{ @"kind": @"listen_done" });
    });
    return 0;
}

int32_t btm_start_local_record(int32_t seconds) {
    btm_stop_audio();
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized) {
        btm_emit(@{ @"kind": @"listen_failed", @"reason": @"permissions" });
        return -1;
    }
    g_pcm_lock = g_pcm_lock ?: [[NSLock alloc] init];
    @synchronized(g_pcm_lock) {
        g_pcm = [NSMutableData data];
    }
    AVAudioEngine *engine = [[AVAudioEngine alloc] init];
    AVAudioInputNode *input = engine.inputNode;
    AVAudioFormat *inFormat = [input outputFormatForBus:0];
    if (!inFormat || inFormat.channelCount == 0 || inFormat.sampleRate <= 0) {
        btm_emit(@{ @"kind": @"listen_failed", @"reason": @"microphone" });
        return -2;
    }
    AVAudioFormat *outFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                                 sampleRate:16000.0
                                                                   channels:1
                                                                interleaved:NO];
    AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:inFormat toFormat:outFormat];
    if (!outFormat || !converter) {
        btm_emit(@{ @"kind": @"listen_failed", @"reason": @"microphone" });
        return -3;
    }
    g_engine = engine;
    NSMutableData *pcm = g_pcm;
    NSLock *lock = g_pcm_lock;
    [input removeTapOnBus:0];
    [input installTapOnBus:0 bufferSize:2048 format:inFormat block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
        (void)when;
        AVAudioFrameCount capacity = (AVAudioFrameCount)((double)buffer.frameLength * 16000.0 / inFormat.sampleRate) + 32;
        AVAudioPCMBuffer *out = [[AVAudioPCMBuffer alloc] initWithPCMFormat:outFormat frameCapacity:capacity];
        if (!out) return;
        __block BOOL fed = NO;
        NSError *err = nil;
        [converter convertToBuffer:out
                             error:&err
                 withInputFromBlock:^AVAudioBuffer * _Nullable(AVAudioPacketCount inNum, AVAudioConverterInputStatus *outStatus) {
            (void)inNum;
            if (fed) {
                *outStatus = AVAudioConverterInputStatus_NoDataNow;
                return nil;
            }
            fed = YES;
            *outStatus = AVAudioConverterInputStatus_HaveData;
            return buffer;
        }];
        if (out.floatChannelData && out.frameLength > 0) {
            [lock lock];
            [pcm appendBytes:out.floatChannelData[0] length:(NSUInteger)out.frameLength * sizeof(float)];
            [lock unlock];
        }
    }];
    [engine prepare];
    NSError *error = nil;
    if (![engine startAndReturnError:&error]) {
        [engine.inputNode removeTapOnBus:0];
        g_engine = nil;
        btm_emit(@{ @"kind": @"listen_failed", @"reason": @"microphone" });
        return -4;
    }
    g_active = YES;
    g_recording = YES;
    NSUInteger generation = g_generation;
    NSTimeInterval delay = seconds > 0 ? (NSTimeInterval)seconds : 4.0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation != g_generation || !g_active || !g_recording) return;
        btm_stop_audio();
        btm_emit(@{ @"kind": @"record_done" });
    });
    return 0;
}

int64_t btm_recorded_pcm(char *out, size_t cap) {
    NSData *pcm = nil;
    if (g_pcm_lock) {
        @synchronized(g_pcm_lock) {
            pcm = [g_pcm copy];
            g_pcm = [NSMutableData data];
        }
    }
    if (!pcm || pcm.length < sizeof(float)) return -1;
    if (!out || cap < pcm.length) return -2;
    memcpy(out, pcm.bytes, pcm.length);
    return (int64_t)pcm.length;
}
