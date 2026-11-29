// rptrace: a Vulkan ICD that forwards to MoltenVK, hides BC formats like bcmask (an
// A16 has none), and counts the call stacks behind each vkCmdEndRendering and the
// commands that make Zink leave a render pass. Mac test tool only (docs/graphics.md,
// GPU time on phones). Run the engine with GALLIUM_THREAD=0, so Zink records on the
// thread that made the GL call and the stacks reach the engine.
//
//   clang -dynamiclib -O2 -o librptrace.dylib rptrace.c -I/opt/homebrew/include
//   VK_DRIVER_FILES=rptrace_icd.json RPTRACE_LOG=FILE
// Every second: "s <epoch> presents=N <command>=N ...". Every 10 s: "b <count> <command>
// <image@base+offset ...>" for the 80 commonest stacks, for bt.py.
#include <dlfcn.h>
#include <execinfo.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>
#include <vulkan/vulkan.h>

typedef PFN_vkVoidFunction (*gipa_t)(VkInstance, const char *);
typedef VkResult (*negotiate_t)(uint32_t *);

static gipa_t real_gipa, real_gpdpa;
static negotiate_t real_negotiate;
static PFN_vkGetDeviceProcAddr real_gdpa;
static PFN_vkGetPhysicalDeviceFeatures real_feat;
static PFN_vkGetPhysicalDeviceFeatures2 real_feat2;
static PFN_vkGetPhysicalDeviceFormatProperties real_fmt;
static PFN_vkGetPhysicalDeviceFormatProperties2 real_fmt2;
static PFN_vkGetPhysicalDeviceImageFormatProperties real_ifmt;
static PFN_vkGetPhysicalDeviceImageFormatProperties2 real_ifmt2;

// counters ---------------------------------------------------------------------
enum { C_PRESENT, C_BEGINR, C_ENDR, C_COPYBUF, C_COPYB2I, C_COPYI2B, C_COPYIMG, C_BLIT, C_BARRIER, C_CLEARCI,
       C_CLEARDS, C_DISPATCH, C_RESOLVE, C_FILL, C_UPDATE, C_SUBMIT, C_DRAW, C_N };
static const char *cname[C_N] = { "presents", "begin_rendering", "end_rendering", "copy_buffer", "copy_buf2img",
	"copy_img2buf", "copy_image", "blit_image", "barrier", "clear_color_image", "clear_ds_image", "dispatch",
	"resolve_image", "fill_buffer", "update_buffer", "submit", "draw" };
static long cnt[C_N];
static FILE *lf;
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;

#define NST 4096
struct st { char key[1400]; long n; };
static struct st *stk;
static int nst;
static int depth = 26;
static __thread int in_rp;   // the recording thread is inside a render pass

static double epoch(void) { struct timeval tv; gettimeofday(&tv, 0); return tv.tv_sec + tv.tv_usec * 1e-6; }

static void note(int c, int withStack)
{
	pthread_mutex_lock(&mu);
	cnt[c]++;
	pthread_mutex_unlock(&mu);
	if (!withStack || !lf) return;
	void *bt[48]; int n = backtrace(bt, 48);
	char key[1400]; int o = snprintf(key, sizeof key, "%s", cname[c]); int took = 0;
	for (int i = 2; i < n && took < depth && o < (int)sizeof key - 80; i++) {
		Dl_info di;
		if (!dladdr(bt[i], &di) || !di.dli_fname) continue;
		const char *b = strrchr(di.dli_fname, '/'); b = b ? b + 1 : di.dli_fname;
		if (!strncmp(b, "librptrace", 10) || !strncmp(b, "libvulkan", 9)) continue;
		o += snprintf(key + o, sizeof key - o, " %s@%lx+%lx", b, (unsigned long)di.dli_fbase,
			(unsigned long)((char *)bt[i] - (char *)di.dli_fbase));
		took++;
	}
	pthread_mutex_lock(&mu);
	int i;
	for (i = 0; i < nst; i++) if (!strcmp(stk[i].key, key)) { stk[i].n++; break; }
	if (i == nst && nst < NST) { strcpy(stk[nst].key, key); stk[nst].n = 1; nst++; }
	pthread_mutex_unlock(&mu);
}

static int cmpst(const void *a, const void *b) { long d = ((const struct st *)b)->n - ((const struct st *)a)->n; return d > 0 ? 1 : d < 0 ? -1 : 0; }

static void *ticker(void *p)
{
	for (int t = 1;; t++) {
		usleep(1000000);
		pthread_mutex_lock(&mu);
		fprintf(lf, "s %.2f", epoch());
		for (int c = 0; c < C_N; c++) { fprintf(lf, " %s=%ld", cname[c], cnt[c]); cnt[c] = 0; }
		fprintf(lf, "\n");
		if (t % 10 == 0) {
			qsort(stk, nst, sizeof *stk, cmpst);
			for (int i = 0; i < nst && i < 80; i++) fprintf(lf, "b %ld %s\n", stk[i].n, stk[i].key);
			nst = 0;
		}
		pthread_mutex_unlock(&mu);
		fflush(lf);
	}
	return p;
}

// wrapped device commands ----------------------------------------------------------
#define REAL(n) static PFN_##n r_##n
REAL(vkCmdBeginRendering); REAL(vkCmdEndRendering); REAL(vkCmdCopyBuffer); REAL(vkCmdCopyBufferToImage);
REAL(vkCmdCopyImageToBuffer); REAL(vkCmdCopyImage); REAL(vkCmdBlitImage); REAL(vkCmdPipelineBarrier);
REAL(vkCmdPipelineBarrier2); REAL(vkCmdClearColorImage); REAL(vkCmdClearDepthStencilImage); REAL(vkCmdDispatch);
REAL(vkCmdResolveImage); REAL(vkCmdFillBuffer); REAL(vkCmdUpdateBuffer); REAL(vkQueuePresentKHR); REAL(vkQueueSubmit);
REAL(vkQueueSubmit2); REAL(vkCmdDraw); REAL(vkCmdDrawIndexed); REAL(vkCmdDrawIndexedIndirect); REAL(vkCmdDrawMultiEXT);
REAL(vkCmdDrawMultiIndexedEXT); REAL(vkCmdDrawIndirect);

static void VKAPI_CALL w_beginr(VkCommandBuffer c, const VkRenderingInfo *i) { note(C_BEGINR, 0); in_rp = 1; r_vkCmdBeginRendering(c, i); }
static void VKAPI_CALL w_endr(VkCommandBuffer c) { note(C_ENDR, 1); in_rp = 0; r_vkCmdEndRendering(c); }
static void VKAPI_CALL w_copybuf(VkCommandBuffer c, VkBuffer s, VkBuffer d, uint32_t n, const VkBufferCopy *r) { note(C_COPYBUF, 0); r_vkCmdCopyBuffer(c, s, d, n, r); }
static void VKAPI_CALL w_b2i(VkCommandBuffer c, VkBuffer s, VkImage d, VkImageLayout l, uint32_t n, const VkBufferImageCopy *r) { note(C_COPYB2I, 0); r_vkCmdCopyBufferToImage(c, s, d, l, n, r); }
static void VKAPI_CALL w_i2b(VkCommandBuffer c, VkImage s, VkImageLayout l, VkBuffer d, uint32_t n, const VkBufferImageCopy *r) { note(C_COPYI2B, 0); r_vkCmdCopyImageToBuffer(c, s, l, d, n, r); }
static void VKAPI_CALL w_cimg(VkCommandBuffer c, VkImage s, VkImageLayout sl, VkImage d, VkImageLayout dl, uint32_t n, const VkImageCopy *r) { note(C_COPYIMG, 0); r_vkCmdCopyImage(c, s, sl, d, dl, n, r); }
static void VKAPI_CALL w_blit(VkCommandBuffer c, VkImage s, VkImageLayout sl, VkImage d, VkImageLayout dl, uint32_t n, const VkImageBlit *r, VkFilter f) { note(C_BLIT, 0); r_vkCmdBlitImage(c, s, sl, d, dl, n, r, f); }
static void VKAPI_CALL w_bar(VkCommandBuffer c, VkPipelineStageFlags a, VkPipelineStageFlags b, VkDependencyFlags f, uint32_t n1, const VkMemoryBarrier *m, uint32_t n2, const VkBufferMemoryBarrier *bm, uint32_t n3, const VkImageMemoryBarrier *im) { note(C_BARRIER, 0); r_vkCmdPipelineBarrier(c, a, b, f, n1, m, n2, bm, n3, im); }
static void VKAPI_CALL w_bar2(VkCommandBuffer c, const VkDependencyInfo *d) { note(C_BARRIER, 0); r_vkCmdPipelineBarrier2(c, d); }
static void VKAPI_CALL w_clc(VkCommandBuffer c, VkImage i, VkImageLayout l, const VkClearColorValue *v, uint32_t n, const VkImageSubresourceRange *r) { note(C_CLEARCI, 0); r_vkCmdClearColorImage(c, i, l, v, n, r); }
static void VKAPI_CALL w_clds(VkCommandBuffer c, VkImage i, VkImageLayout l, const VkClearDepthStencilValue *v, uint32_t n, const VkImageSubresourceRange *r) { note(C_CLEARDS, 0); r_vkCmdClearDepthStencilImage(c, i, l, v, n, r); }
static void VKAPI_CALL w_disp(VkCommandBuffer c, uint32_t x, uint32_t y, uint32_t z) { note(C_DISPATCH, 0); r_vkCmdDispatch(c, x, y, z); }
static void VKAPI_CALL w_res(VkCommandBuffer c, VkImage s, VkImageLayout sl, VkImage d, VkImageLayout dl, uint32_t n, const VkImageResolve *r) { note(C_RESOLVE, 0); r_vkCmdResolveImage(c, s, sl, d, dl, n, r); }
static void VKAPI_CALL w_fill(VkCommandBuffer c, VkBuffer b, VkDeviceSize o, VkDeviceSize s, uint32_t d) { note(C_FILL, 0); r_vkCmdFillBuffer(c, b, o, s, d); }
static void VKAPI_CALL w_upd(VkCommandBuffer c, VkBuffer b, VkDeviceSize o, VkDeviceSize s, const void *d) { note(C_UPDATE, 0); r_vkCmdUpdateBuffer(c, b, o, s, d); }
static VkResult VKAPI_CALL w_pres(VkQueue q, const VkPresentInfoKHR *i) { note(C_PRESENT, 0); return r_vkQueuePresentKHR(q, i); }
static VkResult VKAPI_CALL w_sub(VkQueue q, uint32_t n, const VkSubmitInfo *s, VkFence f) { note(C_SUBMIT, 0); return r_vkQueueSubmit(q, n, s, f); }
static VkResult VKAPI_CALL w_sub2(VkQueue q, uint32_t n, const VkSubmitInfo2 *s, VkFence f) { note(C_SUBMIT, 0); return r_vkQueueSubmit2(q, n, s, f); }
static void VKAPI_CALL w_d(VkCommandBuffer c, uint32_t a, uint32_t b, uint32_t d, uint32_t e) { note(C_DRAW, 0); r_vkCmdDraw(c, a, b, d, e); }
static void VKAPI_CALL w_di(VkCommandBuffer c, uint32_t a, uint32_t b, uint32_t d, int32_t e, uint32_t f) { note(C_DRAW, 0); r_vkCmdDrawIndexed(c, a, b, d, e, f); }
static void VKAPI_CALL w_dii(VkCommandBuffer c, VkBuffer b, VkDeviceSize o, uint32_t n, uint32_t s) { note(C_DRAW, 0); r_vkCmdDrawIndexedIndirect(c, b, o, n, s); }
static void VKAPI_CALL w_dind(VkCommandBuffer c, VkBuffer b, VkDeviceSize o, uint32_t n, uint32_t s) { note(C_DRAW, 0); r_vkCmdDrawIndirect(c, b, o, n, s); }
static void VKAPI_CALL w_dm(VkCommandBuffer c, uint32_t n, const VkMultiDrawInfoEXT *i, uint32_t ic, uint32_t fi, uint32_t st) { note(C_DRAW, 0); r_vkCmdDrawMultiEXT(c, n, i, ic, fi, st); }
static void VKAPI_CALL w_dmi(VkCommandBuffer c, uint32_t n, const VkMultiDrawIndexedInfoEXT *i, uint32_t ic, uint32_t fi, uint32_t st, const int32_t *vo) { note(C_DRAW, 0); r_vkCmdDrawMultiIndexedEXT(c, n, i, ic, fi, st, vo); }

typedef PFN_vkVoidFunction (*lookup_t)(void *, const char *);
// returns our wrapper for a device command, fetching the real one through look
static PFN_vkVoidFunction dev_wrap(const char *name, PFN_vkVoidFunction real)
{
	if (!real) return NULL;
#define D(n, w) if (!strcmp(name, #n) || !strcmp(name, #n "KHR")) { r_##n = (PFN_##n)real; return (PFN_vkVoidFunction)w; }
	D(vkCmdBeginRendering, w_beginr) D(vkCmdEndRendering, w_endr) D(vkCmdCopyBuffer, w_copybuf)
	D(vkCmdCopyBufferToImage, w_b2i) D(vkCmdCopyImageToBuffer, w_i2b) D(vkCmdCopyImage, w_cimg) D(vkCmdBlitImage, w_blit)
	D(vkCmdPipelineBarrier, w_bar) D(vkCmdPipelineBarrier2, w_bar2) D(vkCmdClearColorImage, w_clc)
	D(vkCmdClearDepthStencilImage, w_clds) D(vkCmdDispatch, w_disp) D(vkCmdResolveImage, w_res) D(vkCmdFillBuffer, w_fill)
	D(vkCmdUpdateBuffer, w_upd) D(vkQueuePresentKHR, w_pres) D(vkQueueSubmit, w_sub) D(vkQueueSubmit2, w_sub2)
	D(vkCmdDraw, w_d) D(vkCmdDrawIndexed, w_di) D(vkCmdDrawIndexedIndirect, w_dii) D(vkCmdDrawIndirect, w_dind)
	D(vkCmdDrawMultiEXT, w_dm) D(vkCmdDrawMultiIndexedEXT, w_dmi)
#undef D
	return real;
}

static PFN_vkVoidFunction VKAPI_CALL gdpa(VkDevice d, const char *name)
{
	return dev_wrap(name, real_gdpa(d, name));
}

// BC hiding, as bcmask --------------------------------------------------------------
static int is_bc(VkFormat f) { return f >= VK_FORMAT_BC1_RGB_UNORM_BLOCK && f <= VK_FORMAT_BC7_SRGB_BLOCK; }
static void VKAPI_CALL feat(VkPhysicalDevice pd, VkPhysicalDeviceFeatures *f) { real_feat(pd, f); f->textureCompressionBC = VK_FALSE; }
static void VKAPI_CALL feat2(VkPhysicalDevice pd, VkPhysicalDeviceFeatures2 *f) { real_feat2(pd, f); f->features.textureCompressionBC = VK_FALSE; }
static void VKAPI_CALL fmt(VkPhysicalDevice pd, VkFormat f, VkFormatProperties *p) { real_fmt(pd, f, p); if (is_bc(f)) memset(p, 0, sizeof *p); }
static void VKAPI_CALL fmt2(VkPhysicalDevice pd, VkFormat f, VkFormatProperties2 *p)
{
	real_fmt2(pd, f, p);
	if (!is_bc(f)) return;
	memset(&p->formatProperties, 0, sizeof p->formatProperties);
	for (VkBaseOutStructure *s = p->pNext; s; s = s->pNext)
		if (s->sType == VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_3) {
			VkFormatProperties3 *p3 = (VkFormatProperties3 *)s;
			p3->linearTilingFeatures = p3->optimalTilingFeatures = p3->bufferFeatures = 0;
		}
}
static VkResult VKAPI_CALL ifmt(VkPhysicalDevice pd, VkFormat f, VkImageType t, VkImageTiling ti, VkImageUsageFlags u, VkImageCreateFlags c, VkImageFormatProperties *p)
{ return is_bc(f) ? VK_ERROR_FORMAT_NOT_SUPPORTED : real_ifmt(pd, f, t, ti, u, c, p); }
static VkResult VKAPI_CALL ifmt2(VkPhysicalDevice pd, const VkPhysicalDeviceImageFormatInfo2 *i, VkImageFormatProperties2 *p)
{ return is_bc(i->format) ? VK_ERROR_FORMAT_NOT_SUPPORTED : real_ifmt2(pd, i, p); }

static void load(void)
{
	if (real_gipa) return;
	void *h = dlopen(getenv("RPTRACE_DRIVER") ? getenv("RPTRACE_DRIVER") : "/opt/homebrew/lib/libMoltenVK.dylib", RTLD_NOW | RTLD_LOCAL);
	if (!h) { fprintf(stderr, "rptrace: %s\n", dlerror()); abort(); }
	real_gipa = (gipa_t)dlsym(h, "vk_icdGetInstanceProcAddr");
	real_gpdpa = (gipa_t)dlsym(h, "vk_icdGetPhysicalDeviceProcAddr");
	real_negotiate = (negotiate_t)dlsym(h, "vk_icdNegotiateLoaderICDInterfaceVersion");
	const char *f = getenv("RPTRACE_LOG");
	if (f && *f && (lf = fopen(f, "w"))) {
		stk = calloc(NST, sizeof *stk);
		if (getenv("RPTRACE_DEPTH")) depth = atoi(getenv("RPTRACE_DEPTH"));
		pthread_t th; pthread_create(&th, 0, ticker, 0); pthread_detach(th);
	}
}

#define WRAP(n, fn, real) if (!strcmp(name, n) || !strcmp(name, n "KHR")) { \
	if (!real) real = (void *)orig(inst, n); if (!real) real = (void *)orig(inst, n "KHR"); \
	return real ? (PFN_vkVoidFunction)fn : NULL; }

static PFN_vkVoidFunction wrap(gipa_t orig, VkInstance inst, const char *name)
{
	WRAP("vkGetPhysicalDeviceFeatures2", feat2, real_feat2)
	WRAP("vkGetPhysicalDeviceFormatProperties2", fmt2, real_fmt2)
	WRAP("vkGetPhysicalDeviceImageFormatProperties2", ifmt2, real_ifmt2)
	if (!strcmp(name, "vkGetPhysicalDeviceFeatures")) { real_feat = (void *)orig(inst, name); return (PFN_vkVoidFunction)feat; }
	if (!strcmp(name, "vkGetPhysicalDeviceFormatProperties")) { real_fmt = (void *)orig(inst, name); return (PFN_vkVoidFunction)fmt; }
	if (!strcmp(name, "vkGetPhysicalDeviceImageFormatProperties")) { real_ifmt = (void *)orig(inst, name); return (PFN_vkVoidFunction)ifmt; }
	if (!strcmp(name, "vkGetDeviceProcAddr")) { real_gdpa = (PFN_vkGetDeviceProcAddr)orig(inst, name); return (PFN_vkVoidFunction)gdpa; }
	return dev_wrap(name, orig(inst, name));
}

VKAPI_ATTR VkResult VKAPI_CALL vk_icdNegotiateLoaderICDInterfaceVersion(uint32_t *v)
{ load(); return real_negotiate ? real_negotiate(v) : VK_SUCCESS; }
VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vk_icdGetInstanceProcAddr(VkInstance inst, const char *name)
{ load(); return wrap(real_gipa, inst, name); }
VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vk_icdGetPhysicalDeviceProcAddr(VkInstance inst, const char *name)
{ load(); return real_gpdpa ? wrap(real_gpdpa, inst, name) : NULL; }
