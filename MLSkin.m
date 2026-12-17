#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <mach/mach.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include <strings.h>

#define kMLDir [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/MLSkins"]

/* ---- il2cpp API ---- */
static void*  (*f_domain_get)(void);
static void** (*f_domain_assemblies)(void*, size_t*);
static void*  (*f_asm_image)(void*);
static size_t (*f_img_class_count)(void*);
static void*  (*f_img_class)(void*, size_t);
static const char* (*f_cls_name)(void*);
static const char* (*f_cls_ns)(void*);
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
static NSDictionary *gUnlock, *gEquip, *gPatched;
static dispatch_source_t gTimer;
static NSMutableArray *gOrig;

static void MLlog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap]; va_end(ap);
    NSString *p = [kMLDir stringByAppendingPathComponent:@"mls.log"];
    NSDateFormatter *d = [NSDateFormatter new]; d.dateFormat = @"HH:mm:ss";
    NSString *l = [NSString stringWithFormat:@"[%@] %@\n", [d stringFromDate:NSDate.date], s];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:p];
    if (!h) { [l writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil]; return; }
    if ([h seekToEndOfFile] > 512000) [h truncateFileAtOffset:0];
    [h writeData:[l dataUsingEncoding:NSUTF8StringEncoding]]; [h closeFile];
}

/* ---- patching ---- */
static void patch_ret(void *fn, BOOL one) {
    uint32_t ins[2] = {one ? 0x52800020u : 0x52800000u, 0xD65F03C0u};
    uint32_t *backup = malloc(8); memcpy(backup, fn, 8);
    [gOrig addObject:[NSValue valueWithPointer:fn]];
    kern_return_t k = vm_protect(mach_task_self(), (vm_address_t)fn, 8, false,
                                 VM_PROT_READ|VM_PROT_WRITE|VM_PROT_EXECUTE|VM_PROT_COPY);
    if (k) { MLlog(@"protect fail %d", k); return; }
    memcpy(fn, ins, 8);
    __builtin___clear_cache(fn, (char*)fn + 8);
}

static void *resolve(const char *cls, const char *ns, const char *m) {
    size_t n = 0;
    void **as = f_domain_assemblies(f_domain_get(), &n);
    for (size_t i = 0; i < n; i++) {
        void *img = f_asm_image(as[i]);
        void *c = f_cls_from_name(img, ns, cls);
        if (!c) continue;
        void *mi = f_cls_method(c, m, -1);
        if (mi) return mi;
    }
    return NULL;
}

/* ---- discovery ---- */
static void discover(void) {
    size_t n = 0; int hits = 0;
    void **as = f_domain_assemblies(f_domain_get(), &n);
    MLlog(@"=== DISCOVERY: %zu assemblies", n);
    for (size_t i = 0; i < n && hits < 4000; i++) {
        void *img = f_asm_image(as[i]);
        size_t cc = f_img_class_count(img);
        for (size_t j = 0; j < cc && hits < 4000; j++) {
            void *c = f_img_class(img, j);
            const char *cn = f_cls_name(c);
            if (!cn) continue;
            BOOL clsHit = strcasestr(cn, "skin") != NULL;
            if (!clsHit) continue;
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

/* ---- apply ---- */
static void apply(void) {
    if (!atomic_load(&gOn)) return;
    for (NSDictionary *d in gUnlock) {
        void *mi = resolve([d[@"class"] UTF8String], [d[@"ns"] ?: @"" UTF8String], [d[@"method"] UTF8String]);
        if (!mi) { MLlog(@"unresolved %@::%@", d[@"class"], d[@"method"]); continue; }
        patch_ret(*(void**)mi, [d[@"value"] boolValue]);
    }
    if (!gEquip.count) return;
    void *mi = resolve("SkinManager", "", "SetSkin");
    if (!mi) { MLlog(@"no SkinManager::SetSkin"); return; }
    for (NSString *hid in gEquip) {
        int h = hid.intValue, s = [gEquip[hid] intValue];
        void *args[2] = {&h, &s}; void *exc = NULL;
        f_runtime_invoke(mi, NULL, args, &exc);
        MLlog(@"equip hero %d -> %d%@", h, s, exc ? @" (exception)" : @"");
    }
}
