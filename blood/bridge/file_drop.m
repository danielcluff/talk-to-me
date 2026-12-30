/*
 * File drag-and-drop destination for the Talk to Me Library and Settings windows.
 *
 * Blood's UI package draws the window, while this adapter registers its
 * content view for file URL drags. Dropped and hover events are queued for
 * Blood's main loop, just like the other native platform events.
 */
#import <AppKit/AppKit.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

extern void btm_wake_notify(void);

typedef struct BtmDropNode {
    char *json;
    struct BtmDropNode *next;
} BtmDropNode;

static pthread_mutex_t g_drop_mu = PTHREAD_MUTEX_INITIALIZER;
static BtmDropNode *g_drop_head = NULL;
static BtmDropNode *g_drop_tail = NULL;
static BOOL g_drop_hover = NO;

static void btm_drop_enqueue(NSString *json) {
    if (json.length == 0) return;
    BtmDropNode *node = calloc(1, sizeof(BtmDropNode));
    if (!node) return;
    node->json = strdup(json.UTF8String);
    if (!node->json) {
        free(node);
        return;
    }
    pthread_mutex_lock(&g_drop_mu);
    if (g_drop_tail) g_drop_tail->next = node;
    else g_drop_head = node;
    g_drop_tail = node;
    pthread_mutex_unlock(&g_drop_mu);
    btm_wake_notify();
}

static void btm_drop_emit(NSDictionary *event) {
    if (![NSJSONSerialization isValidJSONObject:event]) return;
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:&error];
    if (!data) return;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    btm_drop_enqueue(json);
}

uint64_t btm_drop_poll(char *out, size_t cap) {
    BtmDropNode *node = NULL;
    pthread_mutex_lock(&g_drop_mu);
    if (g_drop_head) {
        node = g_drop_head;
        g_drop_head = node->next;
        if (!g_drop_head) g_drop_tail = NULL;
    }
    pthread_mutex_unlock(&g_drop_mu);
    if (!node) return 0;
    size_t n = strlen(node->json);
    size_t w = n < cap - 1 ? n : cap - 1;
    if (out && cap > 0) {
        if (w) memcpy(out, node->json, w);
        out[w] = '\0';
    }
    free(node->json);
    free(node);
    return (uint64_t)w;
}

static void btm_drop_set_hover(BOOL active) {
    if (g_drop_hover == active) return;
    g_drop_hover = active;
    btm_drop_emit(@{ @"kind": @"drop_hover", @"active": @(active) });
}

static NSArray<NSString *> *btm_drop_file_paths(id<NSDraggingInfo> sender) {
    NSPasteboard *pb = sender.draggingPasteboard;
    NSArray *urls = [pb readObjectsForClasses:@[ [NSURL class] ]
                                      options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (id item in urls ?: @[]) {
        if (![item isKindOfClass:[NSURL class]]) continue;
        NSURL *url = (NSURL *)item;
        if (url.isFileURL && url.path.length > 0) [paths addObject:url.path];
    }
    return paths;
}

@interface BtmDropRootView : NSView
@end

@implementation BtmDropRootView

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSArray<NSString *> *paths = btm_drop_file_paths(sender);
    if (paths.count == 0) return NSDragOperationNone;
    btm_drop_set_hover(YES);
    return NSDragOperationCopy;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    NSArray<NSString *> *paths = btm_drop_file_paths(sender);
    if (paths.count == 0) {
        btm_drop_set_hover(NO);
        return NSDragOperationNone;
    }
    btm_drop_set_hover(YES);
    return NSDragOperationCopy;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    btm_drop_set_hover(NO);
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    (void)sender;
    return YES;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSArray<NSString *> *paths = btm_drop_file_paths(sender);
    btm_drop_set_hover(NO);
    if (paths.count == 0) return NO;
    btm_drop_emit(@{ @"kind": @"drop_files", @"paths": paths });
    return YES;
}

- (void)draggingEnded:(id<NSDraggingInfo>)sender {
    (void)sender;
    btm_drop_set_hover(NO);
}

@end

int32_t btm_drop_install(void) {
    if (!NSApp) return 0;
    int32_t installed = 0;
    for (NSWindow *window in NSApp.windows) {
        if ([window isKindOfClass:[NSPanel class]]) continue;
        if (![window.title isEqualToString:@"Talk to Me"] &&
            ![window.title isEqualToString:@"Talk to Me Settings"]) continue;
        NSView *root = window.contentView;
        if (!root) continue;
        if (![root isKindOfClass:[BtmDropRootView class]]) {
            object_setClass(root, [BtmDropRootView class]);
        }
        [root registerForDraggedTypes:@[ NSPasteboardTypeFileURL ]];
        installed++;
    }
    return installed;
}
