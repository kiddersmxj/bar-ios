// bcmask: a Vulkan ICD that forwards to MoltenVK and hides BC (S3TC, RGTC, BPTC)
// formats, so the Mac takes the same path as an iPhone without BC: Mesa then
// stores every DXT texture decompressed. Mac test tool only (docs/graphics.md,
// "BC textures on iPhone").
//
//   clang -dynamiclib -O2 -o libbcmask.dylib bcmask.c
//   VK_DRIVER_FILES=.../bcmask_icd.json, BCMASK_DRIVER=/opt/homebrew/lib/libMoltenVK.dylib
//   BCMASK_SWAP_IMAGES=N asks every swapchain for N images (graphics.md, Drawable wait)
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vulkan/vulkan.h>

typedef PFN_vkVoidFunction (*gipa_t)(VkInstance, const char *);
typedef VkResult (*negotiate_t)(uint32_t *);

static gipa_t real_gipa, real_gpdpa;
static negotiate_t real_negotiate;
static PFN_vkGetPhysicalDeviceFeatures real_feat;
static PFN_vkGetPhysicalDeviceFeatures2 real_feat2;
static PFN_vkGetPhysicalDeviceFormatProperties real_fmt;
static PFN_vkGetPhysicalDeviceFormatProperties2 real_fmt2;
static PFN_vkGetPhysicalDeviceImageFormatProperties real_ifmt;
static PFN_vkGetPhysicalDeviceImageFormatProperties2 real_ifmt2;
static PFN_vkGetDeviceProcAddr real_gdpa;
static PFN_vkCreateSwapchainKHR real_swap;
static int swapImages;

static void load(void)
{
	if (real_gipa) return;
	const char *lib = getenv("BCMASK_DRIVER");
	void *h = dlopen(lib ? lib : "/opt/homebrew/lib/libMoltenVK.dylib", RTLD_NOW | RTLD_LOCAL);
	if (!h) { fprintf(stderr, "bcmask: %s\n", dlerror()); abort(); }
	real_gipa = (gipa_t)dlsym(h, "vk_icdGetInstanceProcAddr");
	real_gpdpa = (gipa_t)dlsym(h, "vk_icdGetPhysicalDeviceProcAddr");
	real_negotiate = (negotiate_t)dlsym(h, "vk_icdNegotiateLoaderICDInterfaceVersion");
	const char *n = getenv("BCMASK_SWAP_IMAGES");
	swapImages = n ? atoi(n) : 0;
	fprintf(stderr, "bcmask: BC formats hidden, swapchain images %d (0: as asked)\n", swapImages);
}

static int is_bc(VkFormat f) { return f >= VK_FORMAT_BC1_RGB_UNORM_BLOCK && f <= VK_FORMAT_BC7_SRGB_BLOCK; }

static void VKAPI_CALL feat(VkPhysicalDevice pd, VkPhysicalDeviceFeatures *f)
{ real_feat(pd, f); f->textureCompressionBC = VK_FALSE; }
static void VKAPI_CALL feat2(VkPhysicalDevice pd, VkPhysicalDeviceFeatures2 *f)
{ real_feat2(pd, f); f->features.textureCompressionBC = VK_FALSE; }
static void VKAPI_CALL fmt(VkPhysicalDevice pd, VkFormat f, VkFormatProperties *p)
{ real_fmt(pd, f, p); if (is_bc(f)) memset(p, 0, sizeof *p); }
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
static VkResult VKAPI_CALL ifmt(VkPhysicalDevice pd, VkFormat f, VkImageType t, VkImageTiling ti,
                                VkImageUsageFlags u, VkImageCreateFlags c, VkImageFormatProperties *p)
{ return is_bc(f) ? VK_ERROR_FORMAT_NOT_SUPPORTED : real_ifmt(pd, f, t, ti, u, c, p); }
static VkResult VKAPI_CALL ifmt2(VkPhysicalDevice pd, const VkPhysicalDeviceImageFormatInfo2 *i,
                                 VkImageFormatProperties2 *p)
{ return is_bc(i->format) ? VK_ERROR_FORMAT_NOT_SUPPORTED : real_ifmt2(pd, i, p); }

static VkResult VKAPI_CALL swap(VkDevice d, const VkSwapchainCreateInfoKHR *ci,
                                const VkAllocationCallbacks *a, VkSwapchainKHR *sc)
{
	VkSwapchainCreateInfoKHR c = *ci;
	if (swapImages > 0) c.minImageCount = swapImages;
	fprintf(stderr, "bcmask: swapchain %ux%u, present mode %d, images asked %u, made with %u\n",
	        ci->imageExtent.width, ci->imageExtent.height, ci->presentMode, ci->minImageCount, c.minImageCount);
	return real_swap(d, &c, a, sc);
}
static PFN_vkVoidFunction VKAPI_CALL gdpa(VkDevice d, const char *name)
{
	if (!strcmp(name, "vkCreateSwapchainKHR")) {
		if (!real_swap) real_swap = (PFN_vkCreateSwapchainKHR)real_gdpa(d, name);
		return real_swap ? (PFN_vkVoidFunction)swap : NULL;
	}
	return real_gdpa(d, name);
}

#define WRAP(n, fn, real) if (!strcmp(name, n) || !strcmp(name, n "KHR")) { \
	if (!real) real = (void *)orig(inst, n); if (!real) real = (void *)orig(inst, n "KHR"); \
	return real ? (PFN_vkVoidFunction)fn : NULL; }

static PFN_vkVoidFunction wrap(gipa_t orig, VkInstance inst, const char *name)
{
	WRAP("vkGetPhysicalDeviceFeatures2", feat2, real_feat2)
	WRAP("vkGetPhysicalDeviceFormatProperties2", fmt2, real_fmt2)
	WRAP("vkGetPhysicalDeviceImageFormatProperties2", ifmt2, real_ifmt2)
	if (!strcmp(name, "vkGetDeviceProcAddr")) { real_gdpa = (void *)orig(inst, name); return real_gdpa ? (PFN_vkVoidFunction)gdpa : NULL; }
	if (!strcmp(name, "vkCreateSwapchainKHR")) { real_swap = (void *)orig(inst, name); return real_swap ? (PFN_vkVoidFunction)swap : NULL; }
	if (!strcmp(name, "vkGetPhysicalDeviceFeatures")) { real_feat = (void *)orig(inst, name); return (PFN_vkVoidFunction)feat; }
	if (!strcmp(name, "vkGetPhysicalDeviceFormatProperties")) { real_fmt = (void *)orig(inst, name); return (PFN_vkVoidFunction)fmt; }
	if (!strcmp(name, "vkGetPhysicalDeviceImageFormatProperties")) { real_ifmt = (void *)orig(inst, name); return (PFN_vkVoidFunction)ifmt; }
	return orig(inst, name);
}

VKAPI_ATTR VkResult VKAPI_CALL vk_icdNegotiateLoaderICDInterfaceVersion(uint32_t *v)
{ load(); return real_negotiate ? real_negotiate(v) : VK_SUCCESS; }
VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vk_icdGetInstanceProcAddr(VkInstance inst, const char *name)
{ load(); return wrap(real_gipa, inst, name); }
VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vk_icdGetPhysicalDeviceProcAddr(VkInstance inst, const char *name)
{ load(); return real_gpdpa ? wrap(real_gpdpa, inst, name) : NULL; }
