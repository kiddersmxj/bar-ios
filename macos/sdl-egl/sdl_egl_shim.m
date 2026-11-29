// SDL2 GL calls redirected to Mesa EGL (zink on MoltenVK) on macOS.
//
// Loaded into the engine with DYLD_INSERT_LIBRARIES. It replaces the SDL_GL_*
// functions the engine uses: the context is a Mesa EGL context on the
// surfaceless platform. Two ways to show a frame:
//
//   direct (default): an EGL window surface on a CAMetalLayer. Zink's kopper
//     presents into the layer through VK_EXT_metal_surface (Mesa patch
//     present-0001). No copy.
//   copy: render into a pbuffer the size of the window; on swap read it back
//     and blit it into the layer. One CPU copy per frame. Falls back to this
//     if the window surface cannot be made.
//
// Env: SDLEGL_DEBUG=1 logs each step to stderr.
//      SDLEGL_PRESENT=copy picks the copy path.
//      SDLEGL_SCALE=2 (direct only) renders at that many pixels per window
//      point, as on a Retina phone; the engine sees the larger drawable size.

#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_syswm.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>

#define DYLD_INTERPOSE(_r, _o) \
	__attribute__((used)) static struct { const void* r; const void* o; } _interpose_##_o \
	__attribute__((section("__DATA,__interpose"))) = { (const void*)(unsigned long)&_r, (const void*)(unsigned long)&_o };

static int dbg = -1;
#define LOG(...) do { if (dbg < 0) dbg = getenv("SDLEGL_DEBUG") != NULL; if (dbg) { fprintf(stderr, "[sdlegl] " __VA_ARGS__); fputc('\n', stderr); } } while (0)

typedef struct Ctx { EGLContext ctx; } Ctx;

static EGLDisplay dpy = EGL_NO_DISPLAY;
static EGLConfig cfg;
static EGLSurface pbuf = EGL_NO_SURFACE;
static int pbW, pbH;
static Ctx* cur = NULL;
static SDL_Window* curWin = NULL;
static int swapInterval = 0;
static int direct = -1;          // 1 direct present, 0 copy
static EGLSurface winSurf = EGL_NO_SURFACE;
static double drawScale = 1.0;

static void setupLayer(SDL_Window* w);

static int wantDirect(void) {
	if (direct < 0) {
		const char* p = getenv("SDLEGL_PRESENT");
		direct = !(p && !strcmp(p, "copy"));
		const char* sc = getenv("SDLEGL_SCALE");
		if (sc && atof(sc) > 0) drawScale = atof(sc);
	}
	return direct;
}

static EGLSurface drawSurf(void) { return direct == 1 ? winSurf : pbuf; }

static int attrMajor = 2, attrMinor = 1, attrProfile = 0, attrFlags = 0;
static int attrDepth = 24, attrStencil = 8, attrMS = 0, attrMSBufs = 0;

static id<MTLDevice> mtlDev;
static id<MTLCommandQueue> mtlQueue;
static CAMetalLayer* mtlLayer;
static id<MTLTexture> mtlTex;
static void* readBuf;
static size_t readBufSize;

static int initDisplay(void) {
	if (dpy != EGL_NO_DISPLAY)
		return 1;
	PFNEGLGETPLATFORMDISPLAYEXTPROC getPD = (PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
	dpy = getPD ? getPD(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL) : eglGetDisplay(EGL_DEFAULT_DISPLAY);
	EGLint maj, min;
	if (dpy == EGL_NO_DISPLAY || !eglInitialize(dpy, &maj, &min)) {
		fprintf(stderr, "[sdlegl] eglInitialize failed 0x%x\n", eglGetError());
		dpy = EGL_NO_DISPLAY;
		return 0;
	}
	LOG("EGL %d.%d vendor=%s", maj, min, eglQueryString(dpy, EGL_VENDOR));
	if (!eglBindAPI(EGL_OPENGL_API)) {
		fprintf(stderr, "[sdlegl] eglBindAPI(GL) failed 0x%x\n", eglGetError());
		return 0;
	}
	const EGLint ca[] = {
		EGL_SURFACE_TYPE, wantDirect() ? (EGL_PBUFFER_BIT | EGL_WINDOW_BIT) : EGL_PBUFFER_BIT,
		EGL_RENDERABLE_TYPE, EGL_OPENGL_BIT,
		EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
		EGL_DEPTH_SIZE, attrDepth, EGL_STENCIL_SIZE, attrStencil, EGL_NONE };
	EGLint n = 0;
	if (!eglChooseConfig(dpy, ca, &cfg, 1, &n) || n < 1) {
		if (direct == 1) {
			fprintf(stderr, "[sdlegl] no window config, using the copy path\n");
			direct = 0;
			dpy = EGL_NO_DISPLAY;
			return initDisplay();
		}
		fprintf(stderr, "[sdlegl] no EGL config (0x%x)\n", eglGetError());
		return 0;
	}
	return 1;
}

static void ensurePbuffer(SDL_Window* w) {
	if (direct == 1)
		return;
	int ww = 0, hh = 0;
	SDL_GetWindowSize(w, &ww, &hh);
	if (ww <= 0) ww = 1;
	if (hh <= 0) hh = 1;
	if (pbuf != EGL_NO_SURFACE && ww == pbW && hh == pbH)
		return;
	EGLSurface old = pbuf;
	const EGLint pa[] = { EGL_WIDTH, ww, EGL_HEIGHT, hh, EGL_NONE };
	pbuf = eglCreatePbufferSurface(dpy, cfg, pa);
	if (pbuf == EGL_NO_SURFACE) {
		fprintf(stderr, "[sdlegl] eglCreatePbufferSurface %dx%d failed 0x%x\n", ww, hh, eglGetError());
		pbuf = old;
		return;
	}
	pbW = ww; pbH = hh;
	LOG("pbuffer %dx%d", ww, hh);
	if (cur)
		eglMakeCurrent(dpy, pbuf, pbuf, cur->ctx);
	if (old != EGL_NO_SURFACE)
		eglDestroySurface(dpy, old);
}

static int my_SetAttribute(SDL_GLattr a, int v) {
	switch (a) {
	case SDL_GL_CONTEXT_MAJOR_VERSION: attrMajor = v; break;
	case SDL_GL_CONTEXT_MINOR_VERSION: attrMinor = v; break;
	case SDL_GL_CONTEXT_PROFILE_MASK: attrProfile = v; break;
	case SDL_GL_CONTEXT_FLAGS: attrFlags = v; break;
	case SDL_GL_DEPTH_SIZE: attrDepth = v; break;
	case SDL_GL_STENCIL_SIZE: attrStencil = v; break;
	case SDL_GL_MULTISAMPLESAMPLES: attrMS = v; break;
	case SDL_GL_MULTISAMPLEBUFFERS: attrMSBufs = v; break;
	default: break;
	}
	return 0;
}
DYLD_INTERPOSE(my_SetAttribute, SDL_GL_SetAttribute)

static int my_GetAttribute(SDL_GLattr a, int* v) {
	switch (a) {
	case SDL_GL_CONTEXT_MAJOR_VERSION: *v = attrMajor; return 0;
	case SDL_GL_CONTEXT_MINOR_VERSION: *v = attrMinor; return 0;
	case SDL_GL_CONTEXT_PROFILE_MASK: *v = attrProfile; return 0;
	case SDL_GL_CONTEXT_FLAGS: *v = attrFlags; return 0;
	case SDL_GL_DEPTH_SIZE: *v = attrDepth; return 0;
	case SDL_GL_STENCIL_SIZE: *v = attrStencil; return 0;
	case SDL_GL_MULTISAMPLESAMPLES: *v = 0; return 0;
	case SDL_GL_MULTISAMPLEBUFFERS: *v = 0; return 0;
	case SDL_GL_DOUBLEBUFFER: *v = 1; return 0;
	case SDL_GL_RED_SIZE: case SDL_GL_GREEN_SIZE: case SDL_GL_BLUE_SIZE: case SDL_GL_ALPHA_SIZE: *v = 8; return 0;
	default: *v = 0; return 0;
	}
}
DYLD_INTERPOSE(my_GetAttribute, SDL_GL_GetAttribute)

static SDL_GLContext my_CreateContext(SDL_Window* w) {
	if (!initDisplay())
		return NULL;
	EGLint a[16]; int i = 0;
	a[i++] = EGL_CONTEXT_MAJOR_VERSION; a[i++] = attrMajor;
	a[i++] = EGL_CONTEXT_MINOR_VERSION; a[i++] = attrMinor;
	if (attrMajor * 10 + attrMinor >= 32) {
		a[i++] = EGL_CONTEXT_OPENGL_PROFILE_MASK;
		a[i++] = (attrProfile == SDL_GL_CONTEXT_PROFILE_CORE) ? EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT : EGL_CONTEXT_OPENGL_COMPATIBILITY_PROFILE_BIT;
	}
	if (attrFlags & SDL_GL_CONTEXT_DEBUG_FLAG) { a[i++] = EGL_CONTEXT_OPENGL_DEBUG; a[i++] = EGL_TRUE; }
	a[i++] = EGL_NONE;
	EGLContext c = eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, a);
	LOG("CreateContext %d.%d profile=%d -> %p (0x%x)", attrMajor, attrMinor, attrProfile, c, c ? 0 : eglGetError());
	if (c == EGL_NO_CONTEXT) {
		SDL_SetError("eglCreateContext %d.%d failed", attrMajor, attrMinor);
		return NULL;
	}
	Ctx* x = calloc(1, sizeof(Ctx));
	x->ctx = c;
	curWin = w;
	if (direct == 1 && winSurf == EGL_NO_SURFACE) {
		setupLayer(w);
		if (mtlLayer)
			winSurf = eglCreateWindowSurface(dpy, cfg, (EGLNativeWindowType)(__bridge void*)mtlLayer, NULL);
		LOG("window surface %p (0x%x)", winSurf, winSurf ? 0 : eglGetError());
		if (winSurf == EGL_NO_SURFACE) {
			fprintf(stderr, "[sdlegl] no window surface, using the copy path\n");
			direct = 0;
			if (mtlLayer) mtlLayer.affineTransform = CGAffineTransformMakeScale(1, -1);
		}
	}
	ensurePbuffer(w);
	eglMakeCurrent(dpy, drawSurf(), drawSurf(), c);
	if (direct == 1)
		eglSwapInterval(dpy, swapInterval);
	cur = x;
	return x;
}
DYLD_INTERPOSE(my_CreateContext, SDL_GL_CreateContext)

static int my_MakeCurrent(SDL_Window* w, SDL_GLContext c) {
	Ctx* x = c;
	if (!x) {
		eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
		cur = NULL;
		return 0;
	}
	if (w) curWin = w;
	if (curWin) ensurePbuffer(curWin);
	cur = x;
	return eglMakeCurrent(dpy, drawSurf(), drawSurf(), x->ctx) ? 0 : -1;
}
DYLD_INTERPOSE(my_MakeCurrent, SDL_GL_MakeCurrent)

static void my_DeleteContext(SDL_GLContext c) {
	Ctx* x = c;
	if (!x) return;
	if (cur == x) { eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT); cur = NULL; }
	eglDestroyContext(dpy, x->ctx);
	free(x);
}
DYLD_INTERPOSE(my_DeleteContext, SDL_GL_DeleteContext)

static SDL_GLContext my_GetCurrentContext(void) { return cur; }
DYLD_INTERPOSE(my_GetCurrentContext, SDL_GL_GetCurrentContext)

static SDL_Window* my_GetCurrentWindow(void) { return curWin; }
DYLD_INTERPOSE(my_GetCurrentWindow, SDL_GL_GetCurrentWindow)

// SDLEGL_GLTRACE=FILE: log every GL texture and buffer allocation (estimated bytes, size,
// format, the engine frames that asked) to FILE, for memory profiling. Off by default.
#include <execinfo.h>
#include <dlfcn.h>
#include <time.h>
static FILE* gltrace = NULL;
static double gltrace_t0;
static double tnow(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return ts.tv_sec + ts.tv_nsec * 1e-9; }
static double fmt_bpp(unsigned f) {
	switch (f) {
	case 0x83F0: case 0x83F1: case 0x8C4C: case 0x8C4D: case 0x9274: case 0x9276: case 0x8DBB: case 0x8DBC: return 0.5;   // DXT1, ETC2 RGB, RGTC1
	case 0x83F2: case 0x83F3: case 0x8C4E: case 0x8C4F: case 0x9278: case 0x8DBD: case 0x8DBE: case 0x8E8C: case 0x8E8D: case 0x8E8E: case 0x8E8F: return 1; // DXT3/5, ETC2 RGBA, RGTC2, BPTC
	case 0x1903: case 0x8229: case 0x8231: case 0x8232: case 0x1906: case 0x1909: return 1;                 // R8, ALPHA, LUMINANCE
	case 0x822B: case 0x822D: case 0x190A: case 0x81A5: return 2;                                           // RG8, R16F, LA, DEPTH16
	case 0x881A: case 0x8230: return 8;                                                                     // RGBA16F, RG32F
	case 0x8815: return 12;                                                                                 // RGB32F
	case 0x8814: return 16;                                                                                 // RGBA32F
	case 0x8D62: return 2;
	default: return 4;
	}
}
static void gltrace_log(const char* what, double bytes, const char* fmt, ...) {
	if (!gltrace) return;
	char buf[256]; va_list ap; va_start(ap, fmt); vsnprintf(buf, sizeof buf, fmt, ap); va_end(ap);
	fprintf(gltrace, "%.3f %s %.0f %s |", tnow() - gltrace_t0, what, bytes, buf);
	if (bytes >= 262144) {
		void* bt[14]; int n = backtrace(bt, 14);
		for (int i = 2; i < n; i++) {
			Dl_info di;
			if (dladdr(bt[i], &di) && di.dli_sname) fprintf(gltrace, " %s", di.dli_sname);
		}
	}
	fputc('\n', gltrace);
}
#define REAL(name, type) static type r_##name
typedef void (*TI2D)(unsigned, int, int, int, int, int, unsigned, unsigned, const void*);
typedef void (*TI3D)(unsigned, int, int, int, int, int, int, unsigned, unsigned, const void*);
typedef void (*CTI2D)(unsigned, int, unsigned, int, int, int, int, const void*);
typedef void (*TS2D)(unsigned, int, unsigned, int, int);
typedef void (*TS3D)(unsigned, int, unsigned, int, int, int);
typedef void (*TTS2D)(unsigned, int, unsigned, int, int);
typedef void (*BD)(unsigned, long, const void*, unsigned);
typedef void (*BS)(unsigned, long, const void*, unsigned);
typedef void (*RBS)(unsigned, unsigned, int, int);
typedef void (*RBSM)(unsigned, int, unsigned, int, int);
REAL(TexImage2D, TI2D); REAL(TexImage3D, TI3D); REAL(CompressedTexImage2D, CTI2D);
REAL(TexStorage2D, TS2D); REAL(TexStorage3D, TS3D); REAL(TextureStorage2D, TTS2D);
REAL(BufferData, BD); REAL(BufferStorage, BS); REAL(NamedBufferStorage, BS); REAL(NamedBufferData, BD);
REAL(RenderbufferStorage, RBS); REAL(RenderbufferStorageMultisample, RBSM);
static double mipsum(int levels) { double s = 0, f = 1; for (int i = 0; i < levels; i++, f /= 4) s += f; return s; }
static void w_TexImage2D(unsigned t, int l, int ifmt, int w, int h, int b, unsigned f, unsigned ty, const void* d) {
	gltrace_log("TexImage2D", w * (double)h * fmt_bpp(ifmt), "t=%x l=%d %dx%d if=%x", t, l, w, h, ifmt); r_TexImage2D(t, l, ifmt, w, h, b, f, ty, d); }
static void w_TexImage3D(unsigned t, int l, int ifmt, int w, int h, int dp, int b, unsigned f, unsigned ty, const void* d) {
	gltrace_log("TexImage3D", w * (double)h * dp * fmt_bpp(ifmt), "t=%x l=%d %dx%dx%d if=%x", t, l, w, h, dp, ifmt); r_TexImage3D(t, l, ifmt, w, h, dp, b, f, ty, d); }
static void w_CompressedTexImage2D(unsigned t, int l, unsigned ifmt, int w, int h, int b, int sz, const void* d) {
	gltrace_log("CompressedTexImage2D", sz, "t=%x l=%d %dx%d if=%x", t, l, w, h, ifmt); r_CompressedTexImage2D(t, l, ifmt, w, h, b, sz, d); }
static void w_TexStorage2D(unsigned t, int lv, unsigned ifmt, int w, int h) {
	gltrace_log("TexStorage2D", w * (double)h * fmt_bpp(ifmt) * mipsum(lv) * (t == 0x8513 ? 6 : 1), "t=%x lv=%d %dx%d if=%x", t, lv, w, h, ifmt); r_TexStorage2D(t, lv, ifmt, w, h); }
static void w_TexStorage3D(unsigned t, int lv, unsigned ifmt, int w, int h, int dp) {
	gltrace_log("TexStorage3D", w * (double)h * dp * fmt_bpp(ifmt) * mipsum(lv), "t=%x lv=%d %dx%dx%d if=%x", t, lv, w, h, dp, ifmt); r_TexStorage3D(t, lv, ifmt, w, h, dp); }
static void w_TextureStorage2D(unsigned tex, int lv, unsigned ifmt, int w, int h) {
	gltrace_log("TextureStorage2D", w * (double)h * fmt_bpp(ifmt) * mipsum(lv), "lv=%d %dx%d if=%x", lv, w, h, ifmt); r_TextureStorage2D(tex, lv, ifmt, w, h); }
static void w_BufferData(unsigned t, long sz, const void* d, unsigned u) {
	gltrace_log("BufferData", sz, "t=%x u=%x", t, u); r_BufferData(t, sz, d, u); }
static void w_BufferStorage(unsigned t, long sz, const void* d, unsigned fl) {
	gltrace_log("BufferStorage", sz, "t=%x fl=%x", t, fl); r_BufferStorage(t, sz, d, fl); }
static void w_NamedBufferStorage(unsigned b, long sz, const void* d, unsigned fl) {
	gltrace_log("NamedBufferStorage", sz, "fl=%x", fl); r_NamedBufferStorage(b, sz, d, fl); }
static void w_NamedBufferData(unsigned b, long sz, const void* d, unsigned u) {
	gltrace_log("NamedBufferData", sz, "u=%x", u); r_NamedBufferData(b, sz, d, u); }
static void w_RenderbufferStorage(unsigned t, unsigned ifmt, int w, int h) {
	gltrace_log("RenderbufferStorage", w * (double)h * fmt_bpp(ifmt), "%dx%d if=%x", w, h, ifmt); r_RenderbufferStorage(t, ifmt, w, h); }
static void w_RenderbufferStorageMultisample(unsigned t, int s, unsigned ifmt, int w, int h) {
	gltrace_log("RenderbufferStorageMS", w * (double)h * fmt_bpp(ifmt) * (s ? s : 1), "s=%d %dx%d if=%x", s, w, h, ifmt); r_RenderbufferStorageMultisample(t, s, ifmt, w, h); }

// With SDLEGL_GLTRACE set, Metal allocations are logged to the same file ("MTL" lines),
// with the calling frames as image+offset for atos.
#import <objc/runtime.h>
static void mtl_log(const char* what, double bytes, const char* desc) {
	if (!gltrace) return;
	fprintf(gltrace, "%.3f MTL%s %.0f %s |", tnow() - gltrace_t0, what, bytes, desc);
	if (bytes >= 262144) {
		void* bt[16]; int n = backtrace(bt, 16);
		for (int i = 2; i < n; i++) {
			Dl_info di;
			if (dladdr(bt[i], &di)) {
				const char* b = strrchr(di.dli_fname, '/');
				fprintf(gltrace, " %s+0x%lx", b ? b + 1 : di.dli_fname, (unsigned long)((char*)bt[i] - (char*)di.dli_fbase));
			}
		}
	}
	fputc('\n', gltrace);
}
static void swz(Class c, SEL s, id (^make)(IMP)) {
	Method m = class_getInstanceMethod(c, s);
	if (!m) return;
	IMP old = method_getImplementation(m);
	method_setImplementation(m, imp_implementationWithBlock(make(old)));
}
__attribute__((constructor)) static void mtltrace_init(void) {
	const char* f = getenv("SDLEGL_GLTRACE");
	if (!f || !*f) return;
	gltrace = fopen(f, "w"); gltrace_t0 = tnow();
	if (!gltrace) return;
	setvbuf(gltrace, NULL, _IOLBF, 0);
	id<MTLDevice> d = MTLCreateSystemDefaultDevice();
	Class c = object_getClass(d);
	swz(c, @selector(newBufferWithLength:options:), ^id(IMP o) { return ^id(id self, NSUInteger len, NSUInteger opt) {
		char b[64]; snprintf(b, sizeof b, "opt=%lx", (unsigned long)opt); mtl_log("Buffer", len, b);
		return ((id (*)(id, SEL, NSUInteger, NSUInteger))o)(self, @selector(newBufferWithLength:options:), len, opt); }; });
	swz(c, @selector(newBufferWithBytes:length:options:), ^id(IMP o) { return ^id(id self, const void* p, NSUInteger len, NSUInteger opt) {
		char b[64]; snprintf(b, sizeof b, "bytes opt=%lx", (unsigned long)opt); mtl_log("Buffer", len, b);
		return ((id (*)(id, SEL, const void*, NSUInteger, NSUInteger))o)(self, @selector(newBufferWithBytes:length:options:), p, len, opt); }; });
	swz(c, @selector(newBufferWithBytesNoCopy:length:options:deallocator:), ^id(IMP o) { return ^id(id self, void* p, NSUInteger len, NSUInteger opt, id dealloc) {
		char b[64]; snprintf(b, sizeof b, "nocopy opt=%lx", (unsigned long)opt); mtl_log("Buffer", len, b);
		return ((id (*)(id, SEL, void*, NSUInteger, NSUInteger, id))o)(self, @selector(newBufferWithBytesNoCopy:length:options:deallocator:), p, len, opt, dealloc); }; });
	swz(c, @selector(newTextureWithDescriptor:), ^id(IMP o) { return ^id(id self, MTLTextureDescriptor* t) {
		MTLSizeAndAlign sa = [self heapTextureSizeAndAlignWithDescriptor:t];
		char b[128]; snprintf(b, sizeof b, "%lux%lux%lu fmt=%lu mips=%lu arr=%lu stor=%lu", (unsigned long)t.width, (unsigned long)t.height, (unsigned long)t.depth,
			(unsigned long)t.pixelFormat, (unsigned long)t.mipmapLevelCount, (unsigned long)t.arrayLength, (unsigned long)t.storageMode);
		mtl_log("Texture", sa.size, b);
		return ((id (*)(id, SEL, id))o)(self, @selector(newTextureWithDescriptor:), t); }; });
	swz(c, @selector(newHeapWithDescriptor:), ^id(IMP o) { return ^id(id self, MTLHeapDescriptor* h) {
		char b[64]; snprintf(b, sizeof b, "stor=%lu", (unsigned long)h.storageMode); mtl_log("Heap", h.size, b);
		return ((id (*)(id, SEL, id))o)(self, @selector(newHeapWithDescriptor:), h); }; });
}

static void* my_GetProcAddress(const char* name) {
	void* p = (void*)eglGetProcAddress(name);
	static int init = 0;
	if (!init) {
		init = 1;
		// the file is opened by mtltrace_init, at load
	}
	if (!gltrace || !p) return p;
#define WRAP(n) if (!strcmp(name, "gl" #n) || !strcmp(name, "gl" #n "EXT") || !strcmp(name, "gl" #n "ARB")) { r_##n = (__typeof__(r_##n))p; return (void*)w_##n; }
	WRAP(TexImage2D) WRAP(TexImage3D) WRAP(CompressedTexImage2D) WRAP(TexStorage2D) WRAP(TexStorage3D)
	WRAP(TextureStorage2D) WRAP(BufferData) WRAP(BufferStorage) WRAP(NamedBufferStorage) WRAP(NamedBufferData)
	WRAP(RenderbufferStorage) WRAP(RenderbufferStorageMultisample)
#undef WRAP
	return p;
}
DYLD_INTERPOSE(my_GetProcAddress, SDL_GL_GetProcAddress)

static int my_SetSwapInterval(int i) {
	swapInterval = i;
	if (direct == 1 && winSurf != EGL_NO_SURFACE)
		eglSwapInterval(dpy, i < 0 ? 0 : i);
	return 0;
}
DYLD_INTERPOSE(my_SetSwapInterval, SDL_GL_SetSwapInterval)

static int my_GetSwapInterval(void) { return swapInterval; }
DYLD_INTERPOSE(my_GetSwapInterval, SDL_GL_GetSwapInterval)

static void my_GetDrawableSize(SDL_Window* w, int* ww, int* hh) {
	SDL_GetWindowSize(w, ww, hh);
	if (direct == 1) {
		*ww = (int)(*ww * drawScale + 0.5);
		*hh = (int)(*hh * drawScale + 0.5);
	}
}
DYLD_INTERPOSE(my_GetDrawableSize, SDL_GL_GetDrawableSize)

static int my_LoadLibrary(const char* p) { (void)p; return 0; }
DYLD_INTERPOSE(my_LoadLibrary, SDL_GL_LoadLibrary)

static void setupLayer(SDL_Window* w) {
	if (mtlLayer) return;
	SDL_SysWMinfo info;
	SDL_VERSION(&info.version);
	if (!SDL_GetWindowWMInfo(w, &info) || info.subsystem != SDL_SYSWM_COCOA) {
		fprintf(stderr, "[sdlegl] no cocoa window: %s\n", SDL_GetError());
		return;
	}
	NSWindow* nsw = info.info.cocoa.window;
	NSView* v = [nsw contentView];
	mtlDev = MTLCreateSystemDefaultDevice();
	mtlQueue = [mtlDev newCommandQueue];
	mtlLayer = [CAMetalLayer layer];
	mtlLayer.device = mtlDev;
	mtlLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
	mtlLayer.framebufferOnly = NO;
	mtlLayer.displaySyncEnabled = NO;
	if (direct == 1) {
		// Kopper presents the right way up and sizes from bounds * contentsScale.
		mtlLayer.contentsScale = drawScale;
	} else {
		// GL rows are bottom-up; flip the layer instead of the pixels.
		mtlLayer.affineTransform = CGAffineTransformMakeScale(1, -1);
	}
	[v setWantsLayer:YES];
	[v setLayer:mtlLayer];
	LOG("metal layer on %s", [[mtlDev name] UTF8String]);
}

typedef void (*PFNREADPIXELS)(int, int, int, int, unsigned, unsigned, void*);
typedef void (*PFNBINDFB)(unsigned, unsigned);
typedef void (*PFNGETINTV)(unsigned, int*);
typedef void (*PFNFINISH)(void);
static PFNREADPIXELS pReadPixels;
static PFNBINDFB pBindFramebuffer;
static PFNGETINTV pGetIntegerv;

#define GL_READ_FRAMEBUFFER 0x8CA8
#define GL_READ_FRAMEBUFFER_BINDING 0x8CAA
#define GL_PIXEL_PACK_BUFFER 0x88EB
#define GL_PIXEL_PACK_BUFFER_BINDING 0x88ED
#define GL_PACK_ALIGNMENT 0x0D05
#define GL_PACK_ROW_LENGTH 0x0D02
#define GL_BGRA 0x80E1
#define GL_UNSIGNED_INT_8_8_8_8_REV 0x8367

static void my_SwapWindow(SDL_Window* w) {
	if (!cur) return;
	if (direct == 1) {
		if (!eglSwapBuffers(dpy, winSurf))
			LOG("eglSwapBuffers failed 0x%x", eglGetError());
		return;
	}
	if (getenv("SDLEGL_NOPRESENT") != NULL) {
		// Measures rendering without the readback. glFinish stands in for the
		// flush the readback otherwise forces; without either the engine hung
		// at game start.
		void (*pFinish)(void) = (void (*)(void))eglGetProcAddress("glFinish");
		pFinish();
	} else {
		@autoreleasepool {
			setupLayer(w);
			if (mtlLayer) {
				if (!pReadPixels) {
					pReadPixels = (PFNREADPIXELS)eglGetProcAddress("glReadPixels");
					pBindFramebuffer = (PFNBINDFB)eglGetProcAddress("glBindFramebuffer");
					pGetIntegerv = (PFNGETINTV)eglGetProcAddress("glGetIntegerv");
				}
				void (*pBindBuffer)(unsigned, unsigned) = (void (*)(unsigned, unsigned))eglGetProcAddress("glBindBuffer");
				void (*pPixelStorei)(unsigned, int) = (void (*)(unsigned, int))eglGetProcAddress("glPixelStorei");
				int prevRead = 0, prevPack = 0, prevAlign = 4, prevRow = 0;
				pGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &prevRead);
				pGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING, &prevPack);
				pGetIntegerv(GL_PACK_ALIGNMENT, &prevAlign);
				pGetIntegerv(GL_PACK_ROW_LENGTH, &prevRow);
				pBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
				pBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
				pPixelStorei(GL_PACK_ALIGNMENT, 4);
				pPixelStorei(GL_PACK_ROW_LENGTH, 0);
				size_t need = (size_t)pbW * pbH * 4;
				if (need > readBufSize) { free(readBuf); readBuf = malloc(need); readBufSize = need; }
				pReadPixels(0, 0, pbW, pbH, GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, readBuf);
				pBindFramebuffer(GL_READ_FRAMEBUFFER, prevRead);
				pBindBuffer(GL_PIXEL_PACK_BUFFER, prevPack);
				pPixelStorei(GL_PACK_ALIGNMENT, prevAlign);
				pPixelStorei(GL_PACK_ROW_LENGTH, prevRow);

				if (!mtlTex || mtlTex.width != (NSUInteger)pbW || mtlTex.height != (NSUInteger)pbH) {
					MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:pbW height:pbH mipmapped:NO];
					d.storageMode = MTLStorageModeShared;
					mtlTex = [mtlDev newTextureWithDescriptor:d];
					mtlLayer.drawableSize = CGSizeMake(pbW, pbH);
				}
				[mtlTex replaceRegion:MTLRegionMake2D(0, 0, pbW, pbH) mipmapLevel:0 withBytes:readBuf bytesPerRow:pbW * 4];
				id<CAMetalDrawable> dr = [mtlLayer nextDrawable];
				if (dr && dr.texture.width == mtlTex.width && dr.texture.height == mtlTex.height) {
					id<MTLCommandBuffer> cb = [mtlQueue commandBuffer];
					id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
					[be copyFromTexture:mtlTex toTexture:dr.texture];
					[be endEncoding];
					[cb presentDrawable:dr];
					[cb commit];
				}
			}
		}
	}
	eglSwapBuffers(dpy, pbuf);
	ensurePbuffer(w);
}
DYLD_INTERPOSE(my_SwapWindow, SDL_GL_SwapWindow)
