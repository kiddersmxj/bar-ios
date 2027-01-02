// The graphical engine's window and GL context on iOS.
//
// The engine asks SDL for a window and a GL context. On iOS SDL's own window is
// a UIKit window made on the calling thread with an EAGL (GLES) context, and the
// engine runs on a thread of its own with desktop GL from Mesa. So the app runs
// SDL with its "dummy" video driver (a window that is only a size) and this file
// takes over the SDL calls that matter:
//
//   SDL_GL_*        Mesa EGL on the surfaceless platform, with a window surface
//                   on GameView's CAMetalLayer. Zink's kopper presents into the
//                   layer through VK_EXT_metal_surface (Mesa present-0001).
//   SDL_CreateWindow and the display queries
//                   the layer's size in points, as SDL on iOS reports it.
//
// scripts/engine-lib.sh renames those functions in libSDL2.a to BARSDL_<name>,
// so SDL's own calls between them still reach SDL, and the engine reaches these.
// Same job as macos/sdl-egl/sdl_egl_shim.m on the Mac (direct present only).
//
// Render size: the engine sets the hint RECOIL_RENDER_SCALE from its RenderScale
// setting (Recoil patch ios-gfx-0002). The layer's contentsScale becomes the
// screen's native scale times that, and SDL_GL_GetDrawableSize reports the
// pixels, which the engine uses for its viewport.
//
// More than one game per process (docs/building.md): the EGL display
// stays initialised for the whole process, everything else is per game.
// bar_display_attach resets the per game state before each start, and
// bar_display_detach, on the engine thread once the engine has returned, drops the
// window surface on the old layer (the engine has deleted its context by then).
// The next game's first context makes a new surface on the new layer.
//
// Background GPU gate: iOS ends an app that submits GPU work from the background.
// The engine's waits while hidden (Recoil ios-0005, net-0004) cover drawing and
// loading, but a thread can be inside a GL call when the app leaves. So every
// Vulkan queue submit and present Zink makes goes through a gate here, which holds
// the calling thread from the moment the app enters the background until it is
// active again (bar_display_gpu_allowed). scripts/engine-lib.sh renames MoltenVK's
// vkGetInstanceProcAddr and vkGetDeviceProcAddr to BARVK_*; the ones below wrap
// them and hand Zink gated queue functions.
//
// Touches: GameView calls bar_display_touch on the main thread. They go to the
// engine as SDL finger events with SDL_PushEvent (thread safe), and the first
// finger also as mouse events unless SDL_HINT_TOUCH_MOUSE_EVENTS is "0", which
// is what SDL's UIKit driver does.

#import <Foundation/Foundation.h>

#if BAR_GFX

#import <QuartzCore/CAMetalLayer.h>
#import <Metal/Metal.h>
#include <SDL2/SDL.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
#include "BarDisplay.h"

// The originals, renamed in libSDL2.a.
extern SDL_Window *BARSDL_SDL_CreateWindow(const char *, int, int, int, int, Uint32);

#define LOG(...) do { fprintf(stderr, "[bardisplay] " __VA_ARGS__); fputc('\n', stderr); } while (0)

static CAMetalLayer *layer;
static int pointsW = 852, pointsH = 393;
static double nativeScale = 3.0;
static double renderScale = 1.0;
static int pixelW, pixelH;

static EGLDisplay dpy = EGL_NO_DISPLAY;
static EGLConfig cfg;
static EGLSurface surf = EGL_NO_SURFACE;
static EGLContext *cur;
static SDL_Window *win;
static _Atomic(Uint32) winID;
// Set while the app is not active (bar_display_visible): no presents, since iOS
// refuses GPU work from the background and then ends the app.
static atomic_int hidden;
static atomic_int hiddenSwaps;
static int swapInterval = 1;
static int attrMajor = 2, attrMinor = 1, attrProfile = 0, attrFlags = 0;
static int attrDepth = 24, attrStencil = 8;
static int contexts;      // live contexts; the surface goes with the last one

enum { MAX_FINGERS = 10 };
static const void *fingerKeys[MAX_FINGERS];
static int mouseFinger = -1;
static float lastX[MAX_FINGERS], lastY[MAX_FINGERS];
static _Atomic(int) frames;

static void dropSurface(void)
{
	if (dpy == EGL_NO_DISPLAY)
		return;
	eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
	cur = NULL;
	if (surf != EGL_NO_SURFACE) {
		if (!eglDestroySurface(dpy, surf))
			LOG("eglDestroySurface failed 0x%x", eglGetError());
		else
			LOG("window surface %p destroyed", surf);
		surf = EGL_NO_SURFACE;
	}
}

void bar_display_attach(void *metalLayer, int w, int h, double scale)
{
	layer = (__bridge CAMetalLayer *)metalLayer;
	pointsW = w > 0 ? w : pointsW;
	pointsH = h > 0 ? h : pointsH;
	nativeScale = scale > 0 ? scale : nativeScale;
	// Per game state: a second game starts from scratch on the new layer.
	renderScale = 1.0;
	pixelW = pixelH = 0;
	win = NULL;
	winID = 0;
	cur = NULL;
	swapInterval = 1;
	attrMajor = 2; attrMinor = 1; attrProfile = 0; attrFlags = 0;
	attrDepth = 24; attrStencil = 8;
	memset(fingerKeys, 0, sizeof(fingerKeys));
	memset(lastX, 0, sizeof(lastX));
	memset(lastY, 0, sizeof(lastY));
	mouseFinger = -1;
	frames = 0;
	if (surf != EGL_NO_SURFACE) {
		LOG("attach: a window surface from the last game was still there");
		dropSurface();
	}
	// SDL must think main() went through SDL_main; the app's own main did.
	SDL_SetMainReady();
	setenv("SDL_VIDEODRIVER", "dummy", 1);
	LOG("layer %dx%d pt, native scale %.2f", pointsW, pointsH, nativeScale);
}

static void setRenderScale(void)
{
	const char *h = SDL_GetHint("RECOIL_RENDER_SCALE");
	double s = h ? atof(h) : 1.0;
	if (s < 0.1 || s > 1.0)
		s = 1.0;
	renderScale = s;
	const double cs = nativeScale * renderScale;
	pixelW = (int)(pointsW * cs + 0.5);
	pixelH = (int)(pointsH * cs + 0.5);
	CAMetalLayer *l = layer;
	const int pw = pixelW, ph = pixelH;
	void (^apply)(void) = ^{
		l.contentsScale = cs;
		l.drawableSize = CGSizeMake(pw, ph);
	};
	if ([NSThread isMainThread]) apply(); else dispatch_sync(dispatch_get_main_queue(), apply);
	LOG("render scale %.3f: %dx%d px (contentsScale %.3f)", renderScale, pixelW, pixelH, cs);
}

static int initDisplay(void)
{
	if (dpy != EGL_NO_DISPLAY)
		return 1;
	PFNEGLGETPLATFORMDISPLAYEXTPROC getPD = (PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
	dpy = getPD ? getPD(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL) : eglGetDisplay(EGL_DEFAULT_DISPLAY);
	EGLint maj, min;
	if (dpy == EGL_NO_DISPLAY || !eglInitialize(dpy, &maj, &min)) {
		LOG("eglInitialize failed 0x%x", eglGetError());
		dpy = EGL_NO_DISPLAY;
		return 0;
	}
	LOG("EGL %d.%d vendor %s", maj, min, eglQueryString(dpy, EGL_VENDOR));
	if (!eglBindAPI(EGL_OPENGL_API)) {
		LOG("eglBindAPI(GL) failed 0x%x", eglGetError());
		return 0;
	}
	const EGLint ca[] = {
		EGL_SURFACE_TYPE, EGL_WINDOW_BIT | EGL_PBUFFER_BIT,
		EGL_RENDERABLE_TYPE, EGL_OPENGL_BIT,
		EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
		EGL_DEPTH_SIZE, attrDepth, EGL_STENCIL_SIZE, attrStencil, EGL_NONE };
	EGLint n = 0;
	if (!eglChooseConfig(dpy, ca, &cfg, 1, &n) || n < 1) {
		LOG("no EGL window config (0x%x)", eglGetError());
		return 0;
	}
	return 1;
}

// ---- window and display: the layer, in points

SDL_Window *SDL_CreateWindow(const char *title, int x, int y, int w, int h, Uint32 flags)
{
	(void)x; (void)y; (void)w; (void)h;
	// The dummy driver has no GL and no fullscreen; the layer is already full screen.
	flags &= ~(Uint32)(SDL_WINDOW_OPENGL | SDL_WINDOW_FULLSCREEN | SDL_WINDOW_FULLSCREEN_DESKTOP | SDL_WINDOW_ALLOW_HIGHDPI);
	win = BARSDL_SDL_CreateWindow(title, 0, 0, pointsW, pointsH, flags);
	if (win) {
		winID = SDL_GetWindowID(win);
		SDL_SetWindowInputFocus(win);
	}
	LOG("window %dx%d pt -> %p %s", pointsW, pointsH, (void *)win, win ? "" : SDL_GetError());
	return win;
}

// The engine moves and resizes the window to fit what it thinks is the desktop
// (it once came out 852x400 pt). The layer does not move: report it as it is.
void SDL_GetWindowSize(SDL_Window *w, int *ww, int *hh)
{
	(void)w;
	if (ww) *ww = pointsW;
	if (hh) *hh = pointsH;
}
void SDL_GetWindowPosition(SDL_Window *w, int *x, int *y) { (void)w; if (x) *x = 0; if (y) *y = 0; }

int SDL_SetWindowFullscreen(SDL_Window *w, Uint32 flags) { (void)w; (void)flags; return 0; }
void SDL_SetWindowSize(SDL_Window *w, int ww, int hh) { (void)w; (void)ww; (void)hh; }
void SDL_SetWindowPosition(SDL_Window *w, int x, int y) { (void)w; (void)x; (void)y; }

int SDL_GetDisplayBounds(int i, SDL_Rect *r)
{
	(void)i;
	*r = (SDL_Rect){ 0, 0, pointsW, pointsH };
	return 0;
}

int SDL_GetDisplayUsableBounds(int i, SDL_Rect *r) { return SDL_GetDisplayBounds(i, r); }

static int fillMode(SDL_DisplayMode *m)
{
	memset(m, 0, sizeof(*m));
	m->format = SDL_PIXELFORMAT_ARGB8888;
	m->w = pointsW;
	m->h = pointsH;
	m->refresh_rate = 60;
	return 0;
}

int SDL_GetDesktopDisplayMode(int i, SDL_DisplayMode *m) { (void)i; return fillMode(m); }
int SDL_GetCurrentDisplayMode(int i, SDL_DisplayMode *m) { (void)i; return fillMode(m); }

// ---- GL: Mesa EGL on the layer

int SDL_GL_LoadLibrary(const char *p) { (void)p; return 0; }
void SDL_GL_UnloadLibrary(void) {}

int SDL_GL_SetAttribute(SDL_GLattr a, int v)
{
	switch (a) {
	case SDL_GL_CONTEXT_MAJOR_VERSION: attrMajor = v; break;
	case SDL_GL_CONTEXT_MINOR_VERSION: attrMinor = v; break;
	case SDL_GL_CONTEXT_PROFILE_MASK: attrProfile = v; break;
	case SDL_GL_CONTEXT_FLAGS: attrFlags = v; break;
	case SDL_GL_DEPTH_SIZE: attrDepth = v; break;
	case SDL_GL_STENCIL_SIZE: attrStencil = v; break;
	default: break;
	}
	return 0;
}

int SDL_GL_GetAttribute(SDL_GLattr a, int *v)
{
	switch (a) {
	case SDL_GL_CONTEXT_MAJOR_VERSION: *v = attrMajor; return 0;
	case SDL_GL_CONTEXT_MINOR_VERSION: *v = attrMinor; return 0;
	case SDL_GL_CONTEXT_PROFILE_MASK: *v = attrProfile; return 0;
	case SDL_GL_CONTEXT_FLAGS: *v = attrFlags; return 0;
	case SDL_GL_DEPTH_SIZE: *v = attrDepth; return 0;
	case SDL_GL_STENCIL_SIZE: *v = attrStencil; return 0;
	case SDL_GL_DOUBLEBUFFER: *v = 1; return 0;
	case SDL_GL_RED_SIZE: case SDL_GL_GREEN_SIZE: case SDL_GL_BLUE_SIZE: case SDL_GL_ALPHA_SIZE: *v = 8; return 0;
	default: *v = 0; return 0;
	}
}

SDL_GLContext SDL_GL_CreateContext(SDL_Window *w)
{
	if (!layer) {
		SDL_SetError("no CAMetalLayer attached (bar_display_attach)");
		return NULL;
	}
	if (!initDisplay()) {
		SDL_SetError("EGL display failed");
		return NULL;
	}
	// The bound API is per thread, and each game runs on a new engine thread: without
	// this a second game asks for GL contexts under GLES and gets EGL_BAD_MATCH.
	if (!eglBindAPI(EGL_OPENGL_API)) {
		SDL_SetError("eglBindAPI(GL) failed 0x%x", eglGetError());
		return NULL;
	}
	EGLint a[16]; int i = 0;
	a[i++] = EGL_CONTEXT_MAJOR_VERSION; a[i++] = attrMajor;
	a[i++] = EGL_CONTEXT_MINOR_VERSION; a[i++] = attrMinor;
	if (attrMajor * 10 + attrMinor >= 32) {
		a[i++] = EGL_CONTEXT_OPENGL_PROFILE_MASK;
		a[i++] = (attrProfile == SDL_GL_CONTEXT_PROFILE_CORE) ? EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT : EGL_CONTEXT_OPENGL_COMPATIBILITY_PROFILE_BIT;
	}
	a[i++] = EGL_NONE;
	EGLContext c = eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, a);
	LOG("context %d.%d profile %d -> %p (0x%x)", attrMajor, attrMinor, attrProfile, c, c ? 0 : eglGetError());
	if (c == EGL_NO_CONTEXT) {
		SDL_SetError("eglCreateContext %d.%d failed", attrMajor, attrMinor);
		return NULL;
	}
	if (surf == EGL_NO_SURFACE) {
		setRenderScale();
		surf = eglCreateWindowSurface(dpy, cfg, (EGLNativeWindowType)(__bridge void *)layer, NULL);
		LOG("window surface %p (0x%x)", surf, surf ? 0 : eglGetError());
		if (surf == EGL_NO_SURFACE) {
			eglDestroyContext(dpy, c);
			SDL_SetError("eglCreateWindowSurface on the CAMetalLayer failed");
			return NULL;
		}
	}
	EGLContext *x = malloc(sizeof(EGLContext));
	*x = c;
	contexts++;
	if (w) win = w;
	eglMakeCurrent(dpy, surf, surf, c);
	eglSwapInterval(dpy, swapInterval < 0 ? 0 : swapInterval);
	cur = x;
	return x;
}

int SDL_GL_MakeCurrent(SDL_Window *w, SDL_GLContext c)
{
	EGLContext *x = c;
	if (!x) {
		eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
		cur = NULL;
		return 0;
	}
	if (w) win = w;
	cur = x;
	return eglMakeCurrent(dpy, surf, surf, *x) ? 0 : -1;
}

void SDL_GL_DeleteContext(SDL_GLContext c)
{
	EGLContext *x = c;
	if (!x) return;
	if (cur == x) { eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT); cur = NULL; }
	eglDestroyContext(dpy, *x);
	free(x);
	if (--contexts <= 0) {
		contexts = 0;
		dropSurface();
	}
}

void bar_display_detach(void)
{
	// The engine has returned: SDL_GL_DeleteContext normally dropped the surface
	// already. Also let go of this thread's EGL state; the next game runs on a new thread.
	if (surf != EGL_NO_SURFACE)
		dropSurface();
	contexts = 0;
	win = NULL;
	winID = 0;
	if (dpy != EGL_NO_DISPLAY)
		eglReleaseThread();
	layer = nil;
	LOG("detached, %d frames presented", (int)frames);
}

SDL_GLContext SDL_GL_GetCurrentContext(void) { return cur; }
SDL_Window *SDL_GL_GetCurrentWindow(void) { return win; }
void *SDL_GL_GetProcAddress(const char *name) { return (void *)eglGetProcAddress(name); }

int SDL_GL_SetSwapInterval(int i)
{
	swapInterval = i;
	if (surf != EGL_NO_SURFACE)
		eglSwapInterval(dpy, i < 0 ? 0 : i);
	return 0;
}

int SDL_GL_GetSwapInterval(void) { return swapInterval; }

void SDL_GL_GetDrawableSize(SDL_Window *w, int *ww, int *hh)
{
	(void)w;
	if (pixelW == 0)
		setRenderScale();
	if (ww) *ww = pixelW;
	if (hh) *hh = pixelH;
}

void SDL_GL_SwapWindow(SDL_Window *w)
{
	(void)w;
	if (!cur) return;
	if (atomic_load(&hidden)) { atomic_fetch_add(&hiddenSwaps, 1); return; }
	if (!eglSwapBuffers(dpy, surf))
		LOG("eglSwapBuffers failed 0x%x", eglGetError());
	frames++;
}

int bar_display_frames(void) { return frames; }

// The layer the engine draws into; BarKeyboard.m puts its key view on the layer's view.
CAMetalLayer *bar_display_layer(void) { return layer; }

void bar_display_quit(void)
{
	SDL_Event e;
	memset(&e, 0, sizeof(e));
	e.type = SDL_QUIT;
	e.common.timestamp = SDL_GetTicks();
	SDL_PushEvent(&e);
}

// ---- app state, from the main thread

void bar_display_visible(int visible)
{
	if ((visible ? 0 : 1) == atomic_load(&hidden)) return;
	atomic_store(&hidden, !visible);
	if (visible) {
		LOG("shown again, %d presents skipped while hidden", atomic_exchange(&hiddenSwaps, 0));
	} else {
		LOG("hidden: no drawing until the app is active again");
	}
	if (!winID) return;  // still loading: the load screen keeps drawing
	SDL_Event e;
	memset(&e, 0, sizeof(e));
	e.type = SDL_WINDOWEVENT;
	e.common.timestamp = SDL_GetTicks();
	e.window.windowID = winID;
	e.window.event = visible ? SDL_WINDOWEVENT_SHOWN : SDL_WINDOWEVENT_HIDDEN;
	SDL_PushEvent(&e);
}

// ---- background GPU gate (see the top of the file)

typedef void (*BarVkVoidFunction)(void);
typedef int32_t BarVkResult;
extern BarVkVoidFunction BARVK_vkGetInstanceProcAddr(void *instance, const char *name);
extern BarVkVoidFunction BARVK_vkGetDeviceProcAddr(void *device, const char *name);
typedef BarVkResult (*BarQueueSubmit)(void *queue, uint32_t count, const void *submits, void *fence);
typedef BarVkResult (*BarQueuePresent)(void *queue, const void *info);

// Set from didEnterBackground until the app is active again.
static atomic_int gpuBlocked;
// Submits inside the driver now, so closing the gate can wait for them.
static atomic_int gpuInSubmit;
static atomic_int gpuHeld;
static _Atomic(BarQueueSubmit) realQueueSubmit, realQueueSubmit2, realQueueSubmit2KHR, realQueueBindSparse;
static _Atomic(BarQueuePresent) realQueuePresent;

static void gateEnter(const char *what)
{
	for (;;) {
		atomic_fetch_add(&gpuInSubmit, 1);
		if (!atomic_load(&gpuBlocked))
			return;
		atomic_fetch_sub(&gpuInSubmit, 1);
		if (atomic_fetch_add(&gpuHeld, 1) == 0)
			NSLog(@"bar: gpu gate: %s held, the app is in the background", what);
		while (atomic_load(&gpuBlocked))
			usleep(20000);
	}
}

static void gateLeave(void) { atomic_fetch_sub(&gpuInSubmit, 1); }

static BarVkResult gatedQueueSubmit(void *q, uint32_t n, const void *s, void *f)
{
	gateEnter("vkQueueSubmit");
	BarVkResult r = atomic_load(&realQueueSubmit)(q, n, s, f);
	gateLeave();
	return r;
}
static BarVkResult gatedQueueSubmit2(void *q, uint32_t n, const void *s, void *f)
{
	gateEnter("vkQueueSubmit2");
	BarVkResult r = atomic_load(&realQueueSubmit2)(q, n, s, f);
	gateLeave();
	return r;
}
static BarVkResult gatedQueueSubmit2KHR(void *q, uint32_t n, const void *s, void *f)
{
	gateEnter("vkQueueSubmit2KHR");
	BarVkResult r = atomic_load(&realQueueSubmit2KHR)(q, n, s, f);
	gateLeave();
	return r;
}
static BarVkResult gatedQueueBindSparse(void *q, uint32_t n, const void *s, void *f)
{
	gateEnter("vkQueueBindSparse");
	BarVkResult r = atomic_load(&realQueueBindSparse)(q, n, s, f);
	gateLeave();
	return r;
}
static BarVkResult gatedQueuePresent(void *q, const void *info)
{
	gateEnter("vkQueuePresentKHR");
	BarVkResult r = atomic_load(&realQueuePresent)(q, info);
	gateLeave();
	return r;
}

BarVkVoidFunction vkGetDeviceProcAddr(void *device, const char *name);

// The gated stand-in for a queue function, after keeping the real one; else f.
static BarVkVoidFunction gated(const char *name, BarVkVoidFunction f)
{
	if (!f || !name) return f;
#define GATE(N, REAL, T, FN) if (strcmp(name, N) == 0) { \
		if (atomic_exchange(&REAL, (T)f) == NULL) NSLog(@"bar: gpu gate on %s", N); \
		return (BarVkVoidFunction)FN; }
	GATE("vkQueueSubmit", realQueueSubmit, BarQueueSubmit, gatedQueueSubmit)
	GATE("vkQueueSubmit2", realQueueSubmit2, BarQueueSubmit, gatedQueueSubmit2)
	GATE("vkQueueSubmit2KHR", realQueueSubmit2KHR, BarQueueSubmit, gatedQueueSubmit2KHR)
	GATE("vkQueueBindSparse", realQueueBindSparse, BarQueueSubmit, gatedQueueBindSparse)
	GATE("vkQueuePresentKHR", realQueuePresent, BarQueuePresent, gatedQueuePresent)
#undef GATE
	if (strcmp(name, "vkGetDeviceProcAddr") == 0)
		return (BarVkVoidFunction)vkGetDeviceProcAddr;
	return f;
}

// Zink's entries into Vulkan (Mesa ios-0004 and ios-gfx-0001), in place of MoltenVK's.
BarVkVoidFunction vkGetDeviceProcAddr(void *device, const char *name)
{
	return gated(name, BARVK_vkGetDeviceProcAddr(device, name));
}

BarVkVoidFunction vkGetInstanceProcAddr(void *instance, const char *name)
{
	return gated(name, BARVK_vkGetInstanceProcAddr(instance, name));
}

void bar_display_gpu_allowed(int allowed)
{
	if (allowed) {
		if (atomic_exchange(&gpuBlocked, 0))
			NSLog(@"bar: gpu gate open, %d submits held while in the background", atomic_exchange(&gpuHeld, 0));
		return;
	}
	if (atomic_exchange(&gpuBlocked, 1))
		return;
	// Let a submit already inside the driver finish, as iOS allows GPU work until
	// didEnterBackground returns. 1 s at most.
	int waited = 0;
	while (atomic_load(&gpuInSubmit) > 0 && waited < 100) { usleep(10000); waited++; }
	NSLog(@"bar: gpu gate closed%s", atomic_load(&gpuInSubmit) > 0 ? ", a submit still in the driver after 1 s" : "");
}

// ---- touches, from the main thread

static const SDL_TouchID touchDevice = 1;

static int fingerSlot(const void *key, int add)
{
	for (int i = 0; i < MAX_FINGERS; i++)
		if (fingerKeys[i] == key) return i;
	if (!add) return -1;
	for (int i = 0; i < MAX_FINGERS; i++)
		if (!fingerKeys[i]) { fingerKeys[i] = key; return i; }
	return -1;
}

static void pushMouse(Uint32 type, int x, int y, int dx, int dy)
{
	SDL_Event e;
	memset(&e, 0, sizeof(e));
	e.type = type;
	e.common.timestamp = SDL_GetTicks();
	if (type == SDL_MOUSEMOTION) {
		e.motion.windowID = winID;
		e.motion.which = SDL_TOUCH_MOUSEID;
		e.motion.state = SDL_BUTTON_LMASK;
		e.motion.x = x; e.motion.y = y;
		e.motion.xrel = dx; e.motion.yrel = dy;
	} else {
		e.button.windowID = winID;
		e.button.which = SDL_TOUCH_MOUSEID;
		e.button.button = SDL_BUTTON_LEFT;
		e.button.state = type == SDL_MOUSEBUTTONDOWN ? SDL_PRESSED : SDL_RELEASED;
		e.button.clicks = 1;
		e.button.x = x; e.button.y = y;
	}
	SDL_PushEvent(&e);
}

void bar_display_touch(int phase, const void *key, double x, double y, double pressure)
{
	if (!winID) return;  // no window yet: the engine is still loading
	int slot = fingerSlot(key, phase == BAR_TOUCH_DOWN);
	if (slot < 0) return;
	const float nx = (float)(x / pointsW), ny = (float)(y / pointsH);
	SDL_Event e;
	if (phase == BAR_TOUCH_CANCEL) {
		// the cancel mark: a motion that does not move, pressure -1; then the up below
		memset(&e, 0, sizeof(e));
		e.type = SDL_FINGERMOTION;
		e.common.timestamp = SDL_GetTicks();
		e.tfinger.touchId = touchDevice;
		e.tfinger.fingerId = slot;
		e.tfinger.x = lastX[slot]; e.tfinger.y = lastY[slot];
		e.tfinger.pressure = -1.0f;
		e.tfinger.windowID = winID;
		SDL_PushEvent(&e);
		phase = BAR_TOUCH_UP;
	}
	memset(&e, 0, sizeof(e));
	e.type = phase == BAR_TOUCH_DOWN ? SDL_FINGERDOWN : phase == BAR_TOUCH_MOVE ? SDL_FINGERMOTION : SDL_FINGERUP;
	e.common.timestamp = SDL_GetTicks();
	e.tfinger.touchId = touchDevice;
	e.tfinger.fingerId = slot;
	e.tfinger.x = nx; e.tfinger.y = ny;
	e.tfinger.dx = phase == BAR_TOUCH_DOWN ? 0 : nx - lastX[slot];
	e.tfinger.dy = phase == BAR_TOUCH_DOWN ? 0 : ny - lastY[slot];
	e.tfinger.pressure = (float)pressure;
	e.tfinger.windowID = winID;
	SDL_PushEvent(&e);

	if (SDL_GetHintBoolean(SDL_HINT_TOUCH_MOUSE_EVENTS, SDL_TRUE)) {
		const int px = (int)x, py = (int)y;
		const int lx = (int)(lastX[slot] * pointsW), ly = (int)(lastY[slot] * pointsH);
		if (phase == BAR_TOUCH_DOWN && mouseFinger < 0) {
			mouseFinger = slot;
			pushMouse(SDL_MOUSEMOTION, px, py, 0, 0);
			pushMouse(SDL_MOUSEBUTTONDOWN, px, py, 0, 0);
		} else if (slot == mouseFinger && phase == BAR_TOUCH_MOVE) {
			pushMouse(SDL_MOUSEMOTION, px, py, px - lx, py - ly);
		} else if (slot == mouseFinger) {
			pushMouse(SDL_MOUSEBUTTONUP, px, py, 0, 0);
			mouseFinger = -1;
		}
	}
	lastX[slot] = nx; lastY[slot] = ny;
	if (phase == BAR_TOUCH_UP)
		fingerKeys[slot] = NULL;
}

#else  // headless build: nothing draws

#include "BarDisplay.h"
void bar_display_attach(void *l, int w, int h, double s) { (void)l; (void)w; (void)h; (void)s; }
void bar_display_detach(void) {}
void bar_display_touch(int p, const void *k, double x, double y, double f) { (void)p; (void)k; (void)x; (void)y; (void)f; }
int bar_display_frames(void) { return 0; }
void bar_display_visible(int v) { (void)v; }
void bar_display_gpu_allowed(int a) { (void)a; }
void bar_display_quit(void) {}

#endif
