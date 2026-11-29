// mtlacct.dylib: live Metal memory by kind and by calling site, against the
// device's own total and phys_footprint. MTLACCT_LOG=FILE, MTLACCT_PERIOD=seconds.
// Every device-level allocation (buffers, textures, heaps) gets a token object
// attached; the token's dealloc runs when the resource is freed.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <execinfo.h>
#include <dlfcn.h>
#include <pthread.h>
#include <mach/mach.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

static FILE* lf; static double t0; static id<MTLDevice> dev;
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary* bysite;   // key -> NSMutableArray [count, bytes]
static long long kindb[16], kindn[16];
static const char* kname[16] = {"heap-shared","heap-private","buf-shared","buf-private","tex-shared","tex-private","tex-memoryless","tex-iosurface","other","IOGPU-shared","IOGPU-private","IOGPU-pooled"};
#define NK 12
static double tnow(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return ts.tv_sec + ts.tv_nsec * 1e-9; }
static uint64_t pfoot(void) { task_vm_info_data_t i; mach_msg_type_number_t c = TASK_VM_INFO_COUNT;
	if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&i, &c)) return 0; return i.phys_footprint; }

static FILE* ev;
@interface MAToken : NSObject { @public long long sz; int kind; NSString* key; uint64_t va, ga; }
@end
@implementation MAToken
- (void)dealloc {
	pthread_mutex_lock(&mu);
	kindb[kind] -= sz; kindn[kind]--;
	if (ev && kind >= 9) fprintf(ev, "F %.3f %llx %llx\n", tnow() - t0, (unsigned long long)va, (unsigned long long)ga);
	NSMutableArray* a = bysite[key];
	if (a) { a[0] = @([a[0] longLongValue] - 1); a[1] = @([a[1] longLongValue] - sz); }
	pthread_mutex_unlock(&mu);
	[key release];
	[super dealloc];
}
@end
static char tokkey;

static NSString* sitekey(void) {
	void* bt[48]; int n = backtrace(bt, 48);
	NSMutableString* s = [NSMutableString string];
	int took = 0, seen = 0;
	for (int i = 3; i < n && took < 7; i++) {
		Dl_info di;
		if (!dladdr(bt[i], &di) || !di.dli_sname) continue;
		const char* b = strrchr(di.dli_fname, '/'); b = b ? b + 1 : di.dli_fname;
		if (!seen && (!strncmp(b, "libMoltenVK", 11) || !strncmp(b, "libgallium", 10) || !strncmp(b, "libvulkan", 9) || !strncmp(b, "spring", 6))) seen = 1;
		if (!seen) continue;
		[s appendFormat:@"%s%s ", !strncmp(b, "libMoltenVK", 11) ? "M:" : !strncmp(b, "spring", 6) ? "S:" : "", di.dli_sname];
		took++;
	}
	return s;
}
static char tokkey2;
static void track(id obj, long long sz, int kind) {
	if (!obj) return;
	MAToken* t = [MAToken new]; t->sz = sz; t->kind = kind; t->va = 0; t->ga = 0;
	if (kind >= 9) t->va = (uint64_t)((void* (*)(id, SEL))objc_msgSend)(obj, @selector(virtualAddress));
	if (kind >= 9) t->ga = ((uint64_t (*)(id, SEL))objc_msgSend)(obj, @selector(gpuAddress));
	NSString* k = [sitekey() retain];
	k = [[NSString stringWithFormat:@"%s %s | %@", kname[kind], kind >= 9 ? object_getClassName(obj) : "", k] retain];
	t->key = k;
	pthread_mutex_lock(&mu);
	kindb[kind] += sz; kindn[kind]++;
	NSMutableArray* a = bysite[k];
	if (!a) { a = [NSMutableArray arrayWithObjects:@0, @0, nil]; bysite[k] = a; }
	a[0] = @([a[0] longLongValue] + 1); a[1] = @([a[1] longLongValue] + sz);
	if (ev && kind >= 9) fprintf(ev, "C %.3f %llx %llx %lld %s\n", tnow() - t0, (unsigned long long)t->va, (unsigned long long)t->ga, sz, k.UTF8String);
	pthread_mutex_unlock(&mu);
	objc_setAssociatedObject(obj, kind >= 9 ? &tokkey2 : &tokkey, t, OBJC_ASSOCIATION_RETAIN);
	[t release];
}
static int stor_kind(int base, NSUInteger stor) {
	if (stor == MTLStorageModePrivate) return base + 1;
	if (stor == MTLStorageModeMemoryless) return 6;
	return base;
}
static void dump(int sites) {
	if (!lf) return;
	pthread_mutex_lock(&mu);
	long long tot = 0; for (int i = 0; i < 9; i++) tot += kindb[i];
	long long io = kindb[9] + kindb[10] + kindb[11];
	fprintf(lf, "=== t=%.1f fp=%lluMB dev=%lluMB tracked=%lldMB iogpu=%lldMB", tnow() - t0, pfoot() >> 20, (unsigned long long)(dev ? dev.currentAllocatedSize >> 20 : 0), tot >> 20, io >> 20);
	for (int i = 0; i < NK; i++) if (kindn[i]) fprintf(lf, " %s=%lld/%lldMB", kname[i], kindn[i], kindb[i] >> 20);
	fputc('\n', lf);
	if (sites) {
		NSArray* ks = [bysite keysSortedByValueUsingComparator:^NSComparisonResult(NSArray* a, NSArray* b) {
			return [b[1] compare:a[1]]; }];
		int k = 0;
		for (NSString* key in ks) {
			NSArray* a = bysite[key];
			if ([a[1] longLongValue] < (4 << 20) || k++ >= 25) break;
			fprintf(lf, "  %6lldMB %5lld  %s\n", [a[1] longLongValue] >> 20, [a[0] longLongValue], key.UTF8String);
		}
	}
	fflush(lf);
	pthread_mutex_unlock(&mu);
}
static void* ticker(void* p) {
	double per = getenv("MTLACCT_PERIOD") ? atof(getenv("MTLACCT_PERIOD")) : 2; int i = 0;
	for (;;) { usleep((useconds_t)(per * 1e6)); @autoreleasepool { dump(++i % 5 == 0); } }
	return p;
}
static void swz(Class c, SEL s, id (^make)(IMP)) {
	Method m = class_getInstanceMethod(c, s);
	if (!m) { if (lf) fprintf(lf, "no method %s\n", sel_getName(s)); return; }
	IMP old = method_getImplementation(m);
	method_setImplementation(m, imp_implementationWithBlock(make(old)));
}
static void sig(int s) { (void)s; dump(1); }
__attribute__((constructor)) static void init(void) {
	const char* f = getenv("MTLACCT_LOG");
	if (!f || !*f) return;
	lf = fopen(f, "w"); if (!lf) return;
	{ char e[1024]; snprintf(e, sizeof e, "%s.ev", f); ev = fopen(e, "w"); }
	t0 = tnow();
	bysite = [NSMutableDictionary new];
	dev = [MTLCreateSystemDefaultDevice() retain];
	Class c = object_getClass(dev);
	swz(c, @selector(newBufferWithLength:options:), ^id(IMP o) { return [^id(id self, NSUInteger len, NSUInteger opt) {
		id r = ((id (*)(id, SEL, NSUInteger, NSUInteger))o)(self, @selector(newBufferWithLength:options:), len, opt);
		track(r, [r allocatedSize], stor_kind(2, (opt & MTLResourceStorageModeMask) >> MTLResourceStorageModeShift)); return r; } copy]; });
	swz(c, @selector(newBufferWithBytes:length:options:), ^id(IMP o) { return [^id(id self, const void* p, NSUInteger len, NSUInteger opt) {
		id r = ((id (*)(id, SEL, const void*, NSUInteger, NSUInteger))o)(self, @selector(newBufferWithBytes:length:options:), p, len, opt);
		track(r, [r allocatedSize], stor_kind(2, (opt & MTLResourceStorageModeMask) >> MTLResourceStorageModeShift)); return r; } copy]; });
	swz(c, @selector(newBufferWithBytesNoCopy:length:options:deallocator:), ^id(IMP o) { return [^id(id self, void* p, NSUInteger len, NSUInteger opt, id dl) {
		id r = ((id (*)(id, SEL, void*, NSUInteger, NSUInteger, id))o)(self, @selector(newBufferWithBytesNoCopy:length:options:deallocator:), p, len, opt, dl);
		track(r, 0, 8); return r; } copy]; });
	swz(c, @selector(newTextureWithDescriptor:), ^id(IMP o) { return [^id(id self, MTLTextureDescriptor* t) {
		id r = ((id (*)(id, SEL, id))o)(self, @selector(newTextureWithDescriptor:), t);
		track(r, [r allocatedSize], stor_kind(4, t.storageMode)); return r; } copy]; });
	swz(c, @selector(newTextureWithDescriptor:iosurface:plane:), ^id(IMP o) { return [^id(id self, MTLTextureDescriptor* t, IOSurfaceRef s, NSUInteger pl) {
		id r = ((id (*)(id, SEL, id, IOSurfaceRef, NSUInteger))o)(self, @selector(newTextureWithDescriptor:iosurface:plane:), t, s, pl);
		track(r, [r allocatedSize], 7); return r; } copy]; });
	swz(c, @selector(newHeapWithDescriptor:), ^id(IMP o) { return [^id(id self, MTLHeapDescriptor* h) {
		id r = ((id (*)(id, SEL, id))o)(self, @selector(newHeapWithDescriptor:), h);
		track(r, [r size], h.storageMode == MTLStorageModePrivate ? 1 : 0); return r; } copy]; });
	{
		Class rc = objc_getClass("IOGPUMetalResource"), pc = objc_getClass("IOGPUMetalPooledResource");
		SEL is = @selector(initWithDevice:remoteStorageResource:options:args:argsSize:);
		swz(rc, is, ^id(IMP o) { return [^id(id self, id d, id rs, uint64_t opt, void* args, uint64_t asz) {
			id r = ((id (*)(id, SEL, id, id, uint64_t, void*, uint64_t))o)(self, is, d, rs, opt, args, asz);
			if (r && !rs) {
				uint64_t sz = ((uint64_t (*)(id, SEL))objc_msgSend)(r, @selector(resourceSize));
				NSUInteger st = ((NSUInteger (*)(id, SEL))objc_msgSend)(r, @selector(storageMode));
				track(r, (long long)sz, (pc && [r isKindOfClass:pc]) ? 11 : st == MTLStorageModePrivate ? 10 : 9);
			}
			return r; } copy]; });
	}
	signal(SIGUSR1, sig);
	pthread_t th; pthread_create(&th, NULL, ticker, NULL); pthread_detach(th);
}
