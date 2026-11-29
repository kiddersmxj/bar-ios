// mtlprof.dylib: real GPU time for Zink on MoltenVK, per second, per render pass.
// MoltenVK's own "Execute a MTLCommandBuffer on GPU" figure is commit-to-complete wall
// time, so it counts time a command buffer waits behind earlier ones. This reads the
// GPU's own times instead.
//
// MTLPROF_LOG=FILE (required). MTLPROF_PASSES=0 skips the per-pass timestamps.
// MTLPROF_BT=1 also counts the call stacks that end a render pass or start a blit or
// compute pass, every 10 s as "b" lines (count, then image@load+address frames) for
// bt.py to symbolise. Run it with MVK_CONFIG_PREFILL_METAL_COMMAND_BUFFERS=1 and
// GALLIUM_THREAD=0, so Metal encoding happens on the thread that made the GL call.
// Each second one "s" line: Mac epoch, presents, GPU busy ms (union of the command
// buffers' GPU spans), command buffers, passes, draws. With passes on, "p" lines
// follow: pass class (colour size and format, depth format, load and store actions),
// passes, draws, GPU ms (vertex plus fragment stage time of each pass).
// Build:
//   clang -dynamiclib -fobjc-arc -O2 -o mtlprof.dylib mtlprof.m -framework Foundation \
//     -framework Metal -framework QuartzCore
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <mach/mach_time.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

#define NSB 16          // sample buffers
#define SBN 4096        // samples in each
#define MAXREC 65536    // pass records in flight (ring)

typedef struct {
	char key[96];
	int kind;           // 0 render, 1 compute, 2 blit
	int sbi, idx, n;    // sample buffer, first sample, samples
	int draws;
	int cb;             // command buffer serial
} Rec;

static FILE* lf;
static id<MTLDevice> dev;
static id<MTLCounterSampleBuffer> sbs[NSB];
static int passesOn;
static double tickNs = 1.0;
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static Rec recs[MAXREC];
static long long recHead;          // next record
static long long sampleHead;       // next sample, across all buffers
static __thread Rec* cur;          // the encoder being recorded on this thread
static __thread int inside;        // inside one of our encoder wrappers

// per-second bucket
static long presents, cbs, passes, draws;
static double busyNs, lastEnd;
static NSMutableDictionary* classes;   // key -> NSMutableArray [n, draws, ns]
static int btOn;
static NSMutableDictionary* stacks;    // "kind frames" -> count

static void noteStack(const char* kind) {
	void* bt[40]; int n = backtrace(bt, 40);
	NSMutableString* k = [NSMutableString stringWithUTF8String:kind];
	int took = 0;
	for (int i = 2; i < n && took < 28; i++) {
		Dl_info di;
		if (!dladdr(bt[i], &di) || !di.dli_fname) continue;
		const char* b = strrchr(di.dli_fname, '/'); b = b ? b + 1 : di.dli_fname;
		if (!strncmp(b, "mtlprof", 7) || !strncmp(b, "libobjc", 7)) continue;
		[k appendFormat:@" %s@%lx+%lx", b, (unsigned long)di.dli_fbase, (unsigned long)((char*)bt[i] - (char*)di.dli_fbase)];
		took++;
	}
	pthread_mutex_lock(&mu);
	stacks[k] = @([stacks[k] longValue] + 1);
	pthread_mutex_unlock(&mu);
}

static double nowEpoch(void) { struct timeval tv; gettimeofday(&tv, 0); return tv.tv_sec + tv.tv_usec * 1e-6; }

static void swz(Class c, SEL s, id (^make)(IMP)) {
	Method m = class_getInstanceMethod(c, s);
	if (!m) { fprintf(lf, "# no method %s on %s\n", sel_getName(s), class_getName(c)); return; }
	IMP old = method_getImplementation(m);
	method_setImplementation(m, imp_implementationWithBlock([make(old) copy]));
}

static const char* act(int a) { return a == MTLLoadActionLoad ? "L" : a == MTLLoadActionClear ? "C" : "-"; }
static const char* sact(int a) { return a == MTLStoreActionStore ? "S" : a == MTLStoreActionMultisampleResolve ? "R" : a == MTLStoreActionStoreAndMultisampleResolve ? "SR" : "-"; }

static Rec* newRec(int kind, int nsamp, int* sbi, int* idx) {
	pthread_mutex_lock(&mu);
	Rec* r = &recs[recHead++ % MAXREC];
	memset(r, 0, sizeof *r);
	r->kind = kind; r->sbi = -1;
	if (passesOn && nsamp) {
		long long s = sampleHead;
		if ((s % SBN) + nsamp > SBN) s += SBN - (s % SBN);   // do not straddle buffers
		sampleHead = s + nsamp;
		r->sbi = (int)((s / SBN) % NSB); r->idx = (int)(s % SBN); r->n = nsamp;
		*sbi = r->sbi; *idx = r->idx;
	}
	pthread_mutex_unlock(&mu);
	return r;
}

static void addClass(const char* key, int d, double ns) {
	NSString* k = [NSString stringWithUTF8String:key];
	NSMutableArray* a = classes[k];
	if (!a) { a = [NSMutableArray arrayWithObjects:@0, @0, @0.0, nil]; classes[k] = a; }
	a[0] = @([a[0] longValue] + 1); a[1] = @([a[1] longValue] + d); a[2] = @([a[2] doubleValue] + ns);
}

static void* ticker(void* p) {
	for (;;) {
		usleep(1000000);
		@autoreleasepool {
			pthread_mutex_lock(&mu);
			fprintf(lf, "s %.2f presents=%ld gpu_ms=%.1f cbs=%ld passes=%ld draws=%ld\n", nowEpoch(), presents, busyNs / 1e6, cbs, passes, draws);
			NSArray* keys = [classes keysSortedByValueUsingComparator:^NSComparisonResult(NSArray* a, NSArray* b) {
				return [b[2] compare:a[2]]; }];
			for (NSString* k in keys) {
				NSArray* a = classes[k];
				fprintf(lf, "p %s n=%ld draws=%ld ms=%.2f\n", [k UTF8String], [a[0] longValue], [a[1] longValue], [a[2] doubleValue] / 1e6);
			}
			[classes removeAllObjects];
			static int tick;
			if (btOn && ++tick % 10 == 0) {
				NSArray* ks = [stacks keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber* a, NSNumber* b) { return [b compare:a]; }];
				int i = 0;
				for (NSString* k in ks) { if (i++ >= 60) break; fprintf(lf, "b %ld %s\n", [stacks[k] longValue], [k UTF8String]); }
				[stacks removeAllObjects];
			}
			presents = cbs = passes = draws = 0; busyNs = 0;
			pthread_mutex_unlock(&mu);
			fflush(lf);
		}
	}
	return p;
}

static void attachRender(MTLRenderPassDescriptor* d, Rec** out) {
	int sbi = 0, idx = 0;
	Rec* r = newRec(0, 4, &sbi, &idx);
	MTLRenderPassColorAttachmentDescriptor* c = d.colorAttachments[0];
	id<MTLTexture> ct = c.texture, dt = d.depthAttachment.texture;
	id<MTLTexture> any = ct ? ct : dt;
	snprintf(r->key, sizeof r->key, "%lux%lu c%lu:%s%s d%lu:%s%s ms%lu",
		(unsigned long)(any ? any.width : d.renderTargetWidth), (unsigned long)(any ? any.height : d.renderTargetHeight),
		(unsigned long)(ct ? ct.pixelFormat : 0), ct ? act(c.loadAction) : "", ct ? sact(c.storeAction) : "",
		(unsigned long)(dt ? dt.pixelFormat : 0), dt ? act(d.depthAttachment.loadAction) : "", dt ? sact(d.depthAttachment.storeAction) : "",
		(unsigned long)(any ? any.sampleCount : 1));
	if (r->sbi >= 0) {
		MTLRenderPassSampleBufferAttachmentDescriptor* s = d.sampleBufferAttachments[0];
		s.sampleBuffer = sbs[r->sbi];
		s.startOfVertexSampleIndex = idx; s.endOfVertexSampleIndex = idx + 1;
		s.startOfFragmentSampleIndex = idx + 2; s.endOfFragmentSampleIndex = idx + 3;
	}
	*out = r;
}

static NSMutableArray* cbRecs(id cb) {
	static char k;
	NSMutableArray* a = objc_getAssociatedObject(cb, &k);
	if (!a) { a = [NSMutableArray array]; objc_setAssociatedObject(cb, &k, a, OBJC_ASSOCIATION_RETAIN); }
	return a;
}

// Render passes: vertex stage time plus fragment stage time (the span from first to last
// would count the wait between the stages, when the GPU runs other passes). Blit and
// compute: start to end.
static double recNs(Rec* r) {
	if (r->sbi < 0) return 0;
	NSData* d = [sbs[r->sbi] resolveCounterRange:NSMakeRange(r->idx, r->n)];
	if (!d || d.length < r->n * sizeof(uint64_t)) return 0;
	const uint64_t* t = d.bytes;
	double ns = 0;
	// a stage that did not run leaves the slot's old value: skip the vertex stage of a
	// pass with no draws, and any stage over 100 ms
	for (int i = (r->kind == 0 && !r->draws) ? 2 : 0; i + 1 < r->n; i += 2) {
		if ((t[i + 1] - t[i]) * tickNs > 1e8) continue;
		if (t[i] == MTLCounterErrorValue || t[i + 1] == MTLCounterErrorValue || !t[i] || t[i + 1] <= t[i]) continue;
		ns += (t[i + 1] - t[i]) * tickNs;
	}
	return ns;
}

__attribute__((constructor)) static void init(void) {
	const char* f = getenv("MTLPROF_LOG");
	if (!f || !*f) return;
	lf = fopen(f, "w"); if (!lf) return;
	passesOn = !getenv("MTLPROF_PASSES") || atoi(getenv("MTLPROF_PASSES")) != 0;
	classes = [NSMutableDictionary new];
	stacks = [NSMutableDictionary new];
	btOn = getenv("MTLPROF_BT") && atoi(getenv("MTLPROF_BT")) != 0;
	dev = MTLCreateSystemDefaultDevice();
	if (passesOn && [dev supportsCounterSampling:MTLCounterSamplingPointAtStageBoundary]) {
		id<MTLCounterSet> ts = nil;
		for (id<MTLCounterSet> s in dev.counterSets) if ([s.name isEqualToString:MTLCommonCounterSetTimestamp]) ts = s;
		MTLCounterSampleBufferDescriptor* sd = [MTLCounterSampleBufferDescriptor new];
		sd.counterSet = ts; sd.storageMode = MTLStorageModeShared; sd.sampleCount = SBN;
		for (int i = 0; i < NSB && ts; i++) {
			NSError* e = nil;
			sbs[i] = [dev newCounterSampleBufferWithDescriptor:sd error:&e];
			if (!sbs[i]) { fprintf(lf, "# sample buffer: %s\n", [[e description] UTF8String]); passesOn = 0; break; }
		}
		if (!ts) passesOn = 0;
		MTLTimestamp c0, g0, c1, g1;
		[dev sampleTimestamps:&c0 gpuTimestamp:&g0]; usleep(200000); [dev sampleTimestamps:&c1 gpuTimestamp:&g1];
		mach_timebase_info_data_t tb; mach_timebase_info(&tb);
		if (g1 > g0) tickNs = (double)(c1 - c0) * tb.numer / tb.denom / (double)(g1 - g0);
	} else passesOn = 0;
	fprintf(lf, "# mtlprof passes=%d tick_ns=%.4f device=%s\n", passesOn, tickNs, [[dev name] UTF8String]);

	id<MTLCommandQueue> q = [dev newCommandQueue];
	id<MTLCommandBuffer> cb = [q commandBuffer];
	Class cbc = object_getClass(cb);
	MTLTextureDescriptor* td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:4 height:4 mipmapped:NO];
	td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
	id<MTLTexture> tex = [dev newTextureWithDescriptor:td];
	MTLRenderPassDescriptor* rp = [MTLRenderPassDescriptor renderPassDescriptor];
	rp.colorAttachments[0].texture = tex;
	id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
	Class rec = object_getClass(re);
	[re endEncoding];
	id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder]; Class bec = object_getClass(be); [be endEncoding];
	id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder]; Class cec = object_getClass(ce); [ce endEncoding];
	fprintf(lf, "# classes cb=%s render=%s blit=%s compute=%s\n", class_getName(cbc), class_getName(rec), class_getName(bec), class_getName(cec));

	swz(cbc, @selector(renderCommandEncoderWithDescriptor:), ^id(IMP o) { return ^id(id self, MTLRenderPassDescriptor* d) {
		if (inside) return ((id (*)(id, SEL, id))o)(self, @selector(renderCommandEncoderWithDescriptor:), d);
		Rec* r = 0; attachRender(d, &r);
		inside = 1;
		id e = ((id (*)(id, SEL, id))o)(self, @selector(renderCommandEncoderWithDescriptor:), d);
		inside = 0;
		[cbRecs(self) addObject:[NSValue valueWithPointer:r]];
		cur = r;
		return e; }; });
	SEL bsel = @selector(blitCommandEncoder), csel = @selector(computeCommandEncoder), cdsel = @selector(computeCommandEncoderWithDispatchType:);
	swz(cbc, bsel, ^id(IMP o) { return ^id(id self) {
		if (inside) return ((id (*)(id, SEL))o)(self, bsel);
		if (btOn) noteStack("blit");
		int sbi = 0, idx = 0; Rec* r = newRec(2, 2, &sbi, &idx); snprintf(r->key, sizeof r->key, "blit");
		id e; inside = 1;
		if (r->sbi >= 0) {
			MTLBlitPassDescriptor* bd = [MTLBlitPassDescriptor blitPassDescriptor];
			bd.sampleBufferAttachments[0].sampleBuffer = sbs[sbi];
			bd.sampleBufferAttachments[0].startOfEncoderSampleIndex = idx;
			bd.sampleBufferAttachments[0].endOfEncoderSampleIndex = idx + 1;
			e = [self blitCommandEncoderWithDescriptor:bd];
		} else e = ((id (*)(id, SEL))o)(self, bsel);
		inside = 0;
		[cbRecs(self) addObject:[NSValue valueWithPointer:r]]; cur = r;
		return e; }; });
	id (^comp)(id, MTLDispatchType, IMP, SEL, int) = [^id(id self, MTLDispatchType dt, IMP o, SEL s, int withType) {
		if (inside) return withType ? ((id (*)(id, SEL, MTLDispatchType))o)(self, s, dt) : ((id (*)(id, SEL))o)(self, s);
		if (btOn) noteStack("compute");
		int sbi = 0, idx = 0; Rec* r = newRec(1, 2, &sbi, &idx); snprintf(r->key, sizeof r->key, "compute");
		id e; inside = 1;
		if (r->sbi >= 0) {
			MTLComputePassDescriptor* cd = [MTLComputePassDescriptor computePassDescriptor];
			cd.dispatchType = dt;
			cd.sampleBufferAttachments[0].sampleBuffer = sbs[sbi];
			cd.sampleBufferAttachments[0].startOfEncoderSampleIndex = idx;
			cd.sampleBufferAttachments[0].endOfEncoderSampleIndex = idx + 1;
			e = [self computeCommandEncoderWithDescriptor:cd];
		} else e = withType ? ((id (*)(id, SEL, MTLDispatchType))o)(self, s, dt) : ((id (*)(id, SEL))o)(self, s);
		inside = 0;
		[cbRecs(self) addObject:[NSValue valueWithPointer:r]]; cur = r;
		return e; } copy];
	swz(cbc, csel, ^id(IMP o) { return ^id(id self) { return comp(self, MTLDispatchTypeSerial, o, csel, 0); }; });
	swz(cbc, cdsel, ^id(IMP o) { return ^id(id self, MTLDispatchType dt) { return comp(self, dt, o, cdsel, 1); }; });

	SEL commit = @selector(commit);
	swz(cbc, commit, ^id(IMP o) { return ^void(id self) {
		NSArray* rs = [cbRecs(self) copy];
		static int shown;
		if (shown < 4 && getenv("MTLPROF_DEBUG")) { shown++; fprintf(lf, "# commit %s recs=%lu\n", object_getClassName(self), (unsigned long)rs.count); }
		[self addCompletedHandler:^(id<MTLCommandBuffer> c) {
			double s = c.GPUStartTime * 1e9, e = c.GPUEndTime * 1e9;
			pthread_mutex_lock(&mu);
			cbs++;
			if (e > s) { double from = s > lastEnd ? s : lastEnd; if (e > from) busyNs += e - from; if (e > lastEnd) lastEnd = e; }
			for (NSValue* v in rs) {
				Rec* r = [v pointerValue];
				passes++; draws += r->draws;
				addClass(r->key, r->draws, recNs(r));
			}
			pthread_mutex_unlock(&mu);
		}];
		((void (*)(id, SEL))o)(self, commit); }; });

	// presents: through the command buffer or the drawable
	SEL pd = @selector(presentDrawable:);
	swz(cbc, pd, ^id(IMP o) { return ^void(id self, id d) {
		pthread_mutex_lock(&mu); presents++; pthread_mutex_unlock(&mu);
		((void (*)(id, SEL, id))o)(self, pd, d); }; });
	Class dc = objc_getClass("CAMetalDrawable");
	if (dc) {
		SEL p0 = @selector(present);
		swz(dc, p0, ^id(IMP o) { return ^void(id self) {
			pthread_mutex_lock(&mu); presents++; pthread_mutex_unlock(&mu);
			((void (*)(id, SEL))o)(self, p0); }; });
	}

	// draws, counted on the encoder being recorded on this thread
	SEL end = @selector(endEncoding);
	Class encs[3] = { rec, bec, cec };
	for (int i = 0; i < 3; i++) {
		int isRender = i == 0;
		swz(encs[i], end, ^id(IMP o) { return ^void(id self) {
			if (btOn && isRender) noteStack("end-render");
			cur = 0; ((void (*)(id, SEL))o)(self, end); }; });
	}
	SEL d1 = @selector(drawPrimitives:vertexStart:vertexCount:instanceCount:baseInstance:);
	swz(rec, d1, ^id(IMP o) { return ^void(id self, MTLPrimitiveType t, NSUInteger a, NSUInteger b, NSUInteger c, NSUInteger d) {
		if (cur) cur->draws++; ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, NSUInteger, NSUInteger, NSUInteger))o)(self, d1, t, a, b, c, d); }; });
	SEL d2 = @selector(drawPrimitives:vertexStart:vertexCount:instanceCount:);
	swz(rec, d2, ^id(IMP o) { return ^void(id self, MTLPrimitiveType t, NSUInteger a, NSUInteger b, NSUInteger c) {
		if (cur) cur->draws++; ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, NSUInteger, NSUInteger))o)(self, d2, t, a, b, c); }; });
	SEL d3 = @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:baseVertex:baseInstance:);
	swz(rec, d3, ^id(IMP o) { return ^void(id self, MTLPrimitiveType t, NSUInteger n, MTLIndexType it, id ib, NSUInteger off, NSUInteger ic, NSInteger bv, NSUInteger bi) {
		if (cur) cur->draws++; ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger, NSUInteger, NSInteger, NSUInteger))o)(self, d3, t, n, it, ib, off, ic, bv, bi); }; });
	SEL d4 = @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:);
	swz(rec, d4, ^id(IMP o) { return ^void(id self, MTLPrimitiveType t, NSUInteger n, MTLIndexType it, id ib, NSUInteger off, NSUInteger ic) {
		if (cur) cur->draws++; ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger, NSUInteger))o)(self, d4, t, n, it, ib, off, ic); }; });
	SEL d5 = @selector(drawIndexedPrimitives:indexType:indexBuffer:indexBufferOffset:indirectBuffer:indirectBufferOffset:);
	swz(rec, d5, ^id(IMP o) { return ^void(id self, MTLPrimitiveType t, MTLIndexType it, id ib, NSUInteger off, id indb, NSUInteger ioff) {
		if (cur) cur->draws++; ((void (*)(id, SEL, MTLPrimitiveType, MTLIndexType, id, NSUInteger, id, NSUInteger))o)(self, d5, t, it, ib, off, indb, ioff); }; });
	SEL d6 = @selector(drawPrimitives:indirectBuffer:indirectBufferOffset:);
	swz(rec, d6, ^id(IMP o) { return ^void(id self, MTLPrimitiveType t, id indb, NSUInteger ioff) {
		if (cur) cur->draws++; ((void (*)(id, SEL, MTLPrimitiveType, id, NSUInteger))o)(self, d6, t, indb, ioff); }; });

	pthread_t th; pthread_create(&th, 0, ticker, 0); pthread_detach(th);
}
