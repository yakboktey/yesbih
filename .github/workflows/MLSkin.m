#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <mach/mach.h>
#include <dlfcn.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdatomic.h>

#define kMLDir [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/MLSkins"]

static void*  (*f_domain_get)(void);
static void** (*f_domain_assemblies)(void*, size_t*);
static void*  (*f_asm_image)(void*);
static size_t (*f_img_class_count)(void*);
static void*  (*f_img_class)(void*, size_t);
static const char* (*f_cls_name)(void*);
static void*  (*f_cls_from_name)(void*, const char*, const char*);
static void*  (*f_cls_method)(void*, const char*, int);
static void*  (*f_cls_methods)(void*, void**);
static const char* (*f_m_name)(void*);
static uint32_t (*f_m_params)(void*);
static void*  (*f_cls_fields)(void*, void**);
static const char* (*f_f_name)(void*);
static void*  (*f_runtime_invoke)(void*, void*, void**, void**);

#define SYM(v, n) v = (void*)dlsym(RTLD_DEFAULT, n)

static _Atomic bool gOn = true;
static NSDictionary *gUnlock, *gEquip;
static NSMutableSet *gDone;
static dispatch_source_t gTimer;
static int gMiss;

static void MLlog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap]; va_end(ap);
    NSString *p = [kMLDir stringByAppendingPathComponent:@"mls.log"];
    NSDateFormatter *d = [NSDateFormatter new]; d.dateFormat = @"HH:mm:ss";
    NSString *l = [NSString stringWithFormat:@"[%@] %@\n", [d stringFromDate:NSDate.date], s];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:p];
    if (!h) { [l writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil]; return; }
    @try {
        if ([h seekToEndOfFile] > 512000) [h truncateFileAtOffset:0];
        [h writeData:[l dataUsingEncoding:NSUTF8StringEncoding]];
        [h closeFile];
    } @catch (__unused NSException *e) {}
}

static void patch_ret(void *fn, BOOL one) {
    if (!fn) return;
    uint32_t ins[2] = {one ? 0x52800020u : 0x52800000u, 0xD65F03C0u};
    kern_return_t k = vm_protect(mach_task_self(), (vm_address_t)fn, 8, false,
                                 VM_PROT_READ|VM_PROT_WRITE|VM_PROT_EXECUTE|VM_PROT_COPY);
    if (k) { MLlog(@"protect fail %d @%p", k, fn); return; }
    memcpy(fn, ins, 8);
    __builtin___clear_cache((char*)fn, (char*)fn + 8);
}

static void *resolve(const char *cls, const char *ns, const char *m) {
    size_t n = 0;
    void **as = f_domain_assemblies(f_domain_get(), &n);
    for (size_t i = 0; i < n; i++) {
        void *c = f_cls_from_name(f_asm_image(as[i]), ns, cls);
        if (!c) continue;
        void *mi = f_cls_method(c, m, -1);
        if (mi) return mi;
    }
    return NULL;
}

static void discover(void) {
    size_t n = 0; int hits = 0;
    void **as = f_domain_assemblies(f_domain_get(), &n);
    MLlog(@"=== DISCOVERY %zu asm", n);
    for (size_t i = 0; i < n && hits < 5000; i++) {
        void *img = f_asm_image(as[i]);
        size_t cc = f_img_class_count(img);
        for (size_t j = 0; j < cc && hits < 5000; j++) {
            void *c = f_img_class(img, j);
            const char *cn = f_cls_name(c);
            if (!cn || !strcasestr(cn, "skin")) continue;
            void *it = NULL;
            while ((it = f_cls_methods(c, &it))) {
                const char *mn = f_m_name(it);
                if (!mn) continue;
                MLlog(@"M %s::%s/%u @%p", cn, mn, f_m_params(it), *(void**)it);
                hits++;
            }
            void *fi = NULL;
            while ((fi = f_cls_fields(c, &fi))) {
                const char *fn = f_f_name(fi);
                if (fn) MLlog(@"F %s::%s", cn, fn);
            }
        }
    }
    MLlog(@"=== DISCOVERY END %d", hits);
}

static void apply(void) {
    if (!atomic_load(&gOn)) return;
    for (NSDictionary *d in gUnlock) {
        NSString *key = [NSString stringWithFormat:@"%@::%@", d[@"class"], d[@"method"]];
        if ([gDone containsObject:key]) continue;
        void *mi = resolve([d[@"class"] UTF8String], [d[@"ns"] ?: @"" UTF8String], [d[@"method"] UTF8String]);
        if (!mi) { MLlog(@"unresolved %@", key); continue; }
        patch_ret(*(void**)mi, [d[@"value"] boolValue]);
        [gDone addObject:key];
        MLlog(@"patched %@", key);
    }
    if (!gEquip.count) return;
    void *mi = resolve("SkinManager", "", "SetSkin");
    if (!mi) { MLlog(@"no SkinManager::SetSkin"); return; }
    for (NSString *hid in gEquip) {
        int h = hid.intValue, s = [gEquip[hid] intValue];
        void *args[2] = {&h, &s}; void *exc = NULL;
        f_runtime_invoke(mi, NULL, args, &exc);
        MLlog(@"equip %d -> %d%@", h, s, exc ? @" EXC" : @"");
    }
}

@interface MLWin : UIWindow @end
@implementation MLWin @end

static MLWin *gWin; static UIButton *gBtn; static BOOL gHidden; static int gTries;

static void MLPaint(void) {
    BOOL on = atomic_load(&gOn);
    gBtn.backgroundColor = on ? [UIColor colorWithRed:0 green:.6 blue:.2 alpha:.75]
                              : [UIColor colorWithRed:.55 green:0 blue:0 alpha:.75];
    UIImage *i = [UIImage systemImageNamed:(on ? @"wrench.and.screwdriver.fill" : @"wrench")];
    if (!i) i = [UIImage systemImageNamed:@"wrench"];
    [gBtn setImage:i forState:UIControlStateNormal];
    gBtn.tintColor = UIColor.whiteColor;
}

static void MLBuild(void) {
    UIWindowScene *sc = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if (s.activationState == UISceneActivationStateForegroundActive) { sc = (UIWindowScene *)s; break; }
    if (!sc && gTries++ < 40) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{ MLBuild(); });
        return;
    }
    if (!sc) { MLlog(@"no scene"); return; }

    NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
    gWin = [[MLWin alloc] initWithWindowScene:sc];
    gWin.frame = CGRectMake(0, 0, 48, 48);
    gWin.windowLevel = UIWindowLevelAlert + 1;
    gWin.backgroundColor = UIColor.clearColor;
    gWin.rootViewController = [UIViewController new];

    gBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    gBtn.frame = gWin.bounds;
    gBtn.layer.cornerRadius = 12;
    gBtn.layer.borderWidth = 1;
    gBtn.layer.borderColor = UIColor.whiteColor.CGColor;
    [gBtn addTarget:nil action:@selector(mlTap) forControlEvents:UIControlEventTouchUpInside];
    [gBtn addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:nil action:@selector(mlPan:)]];
    [gBtn addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:nil action:@selector(mlHide:)]];
    [gWin.rootViewController.view addSubview:gBtn];

    CGPoint c = CGPointMake(u.doubleForKey:@"MLIconX" ?: 60, u.doubleForKey:@"MLIconY" ?: 140);
    if (c.x < 30) c = CGPointMake(60, 140);
    gWin.center = c;
    gWin.hidden = NO;
    MLPaint();
}

@interface NSObject (MLActs) @end
@implementation NSObject (MLActs)
- (void)mlTap {
    atomic_store(&gOn, !atomic_load(&gOn));
    [NSUserDefaults.standardUserDefaults setBool:atomic_load(&gOn) forKey:@"MLInjection"];
    MLlog(@"injection %@", atomic_load(&gOn) ? @"ON" : @"OFF");
    MLPaint();
    if (atomic_load(&gOn)) apply();
}
- (void)mlPan:(UIPanGestureRecognizer *)g {
    CGPoint d = [g translationInView:gWin];
    gWin.center = CGPointMake(gWin.center.x + d.x, gWin.center.y + d.y);
    [g translationInView:gWin];
    if (g.state == UIGestureRecognizerStateEnded) {
        [NSUserDefaults.standardUserDefaults setDouble:gWin.center.x forKey:@"MLIconX"];
        [NSUserDefaults.standardUserDefaults setDouble:gWin.center.y forKey:@"MLIconY"];
    }
}
- (void)mlHide:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    gHidden = !gHidden; gWin.hidden = gHidden;
    MLlog(@"overlay %@", gHidden ? @"hidden" : @"shown");
}
@end

__attribute__((constructor)) static void init(void) {
    [NSFileManager.defaultManager createDirectoryAtPath:kMLDir withIntermediateDirectories:YES attributes:nil error:nil];

    SYM(f_domain_get, "il2cpp_domain_get");
    SYM(f_domain_assemblies, "il2cpp_domain_get_assemblies");
    SYM(f_asm_image, "il2cpp_assembly_get_image");
    SYM(f_img_class_count, "il2cpp_image_get_class_count");
    SYM(f_img_class, "il2cpp_image_get_class");
    SYM(f_cls_name, "il2cpp_class_get_name");
    SYM(f_cls_from_name, "il2cpp_class_from_name");
    SYM(f_cls_method, "il2cpp_class_get_method_from_name");
    SYM(f_cls_methods, "il2cpp_class_get_methods");
    SYM(f_m_name, "il2cpp_method_get_name");
    SYM(f_m_params, "il2cpp_method_get_param_count");
    SYM(f_cls_fields, "il2cpp_class_get_fields");
    SYM(f_f_name, "il2cpp_field_get_name");
    SYM(f_runtime_invoke, "il2cpp_runtime_invoke");

    gMiss = !(f_domain_get && f_domain_assemblies && f_asm_image && f_img_class_count &&
              f_img_class && f_cls_name && f_cls_from_name && f_cls_method && f_cls_methods &&
              f_m_name && f_m_params && f_cls_fields && f_f_name && f_runtime_invoke);
    MLlog(@"=== launch 2.2.38 · il2cpp %@", gMiss ? @"MISSING" : @"ok");

    gDone = [NSMutableSet set];
    gUnlock = [NSArray arrayWithContentsOfFile:[kMLDir stringByAppendingPathComponent:@"unlock.plist"]];
    gEquip  = [NSDictionary dictionaryWithContentsOfFile:[kMLDir stringByAppendingPathComponent:@"equip.plist"]];

    NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
    if ([u objectForKey:@"MLInjection"]) atomic_store(&gOn, [u boolForKey:@"MLInjection"]);

    if (!gMiss) {
        dispatch_async(dispatch_get_global_queue(0, 0), ^{ discover(); });
        gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                                  3 * NSEC_PER_SEC, NSEC_PER_SEC);
        dispatch_source_set_event_handler(gTimer, ^{ apply(); });
        dispatch_resume(gTimer);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{ MLBuild(); });
}
