// ddsastc: rewrite a BC1/BC2/BC3 (DXT1/3/5) DDS as ASTC 4x4 in a DDS file that
// Recoil reads with patches/recoil/astc-0001 (FourCC "AS44").
//
//   ddsastc IN.dds OUT.dds [--flip] [--halve N] [--preset fast|medium|thorough]
//
// --halve N drops the N largest levels when the smaller side allows it, by the
// same rule as the engine's TextureDetail (a side under 512 is never halved).
// The source size goes into dwReserved1[0..1] so the engine can still apply
// TextureDetail relative to the original. --flip stores every level upside
// down, because the engine flips DDS images on load and cannot flip ASTC.
// Exit 0 written, 2 skipped (not a 2D DXT texture), 1 error.
//
// The same code is the app's phone converter (ios/BarContent, target CAstc):
// built with DDSASTC_NO_MAIN it is only ddsastc_convert(), include/ddsastc.h.
// Levels are decoded and encoded one at a time, so memory is the source file,
// the output and two levels as RGBA.
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#define BCDEC_IMPLEMENTATION
#define BCDEC_STATIC
#include "bcdec.h"
#include "astcenc.h"

extern "C" int ddsastc_convert(const uint8_t *in, size_t size, int flip, int halve, int preset,
                               unsigned threads, uint8_t **out, size_t *out_size);

namespace {

struct Level { int w, h; std::vector<uint8_t> rgba; };

uint32_t rd32(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
void wr32(uint8_t *v, uint32_t x) { for (int i = 0; i < 4; i++) v[i] = x >> (8 * i); }

Level decode(const uint8_t *src, int w, int h, int fmt)
{
	Level l{w, h, std::vector<uint8_t>((size_t)w * h * 4)};
	uint8_t blk[16 * 4];
	for (int by = 0; by < (h + 3) / 4; by++)
		for (int bx = 0; bx < (w + 3) / 4; bx++) {
			if (fmt == 1) { bcdec_bc1(src, blk, 16); src += 8; }
			else if (fmt == 2) { bcdec_bc2(src, blk, 16); src += 16; }
			else { bcdec_bc3(src, blk, 16); src += 16; }
			for (int y = 0; y < 4 && by * 4 + y < h; y++)
				for (int x = 0; x < 4 && bx * 4 + x < w; x++)
					memcpy(&l.rgba[((size_t)(by * 4 + y) * w + bx * 4 + x) * 4], &blk[(y * 4 + x) * 4], 4);
		}
	return l;
}

Level half(const Level &s)
{
	Level l{std::max(1, s.w / 2), std::max(1, s.h / 2), {}};
	l.rgba.resize((size_t)l.w * l.h * 4);
	for (int y = 0; y < l.h; y++)
		for (int x = 0; x < l.w; x++)
			for (int c = 0; c < 4; c++) {
				int x0 = std::min(2 * x, s.w - 1), x1 = std::min(2 * x + 1, s.w - 1);
				int y0 = std::min(2 * y, s.h - 1), y1 = std::min(2 * y + 1, s.h - 1);
				int sum = s.rgba[((size_t)y0 * s.w + x0) * 4 + c] + s.rgba[((size_t)y0 * s.w + x1) * 4 + c]
				        + s.rgba[((size_t)y1 * s.w + x0) * 4 + c] + s.rgba[((size_t)y1 * s.w + x1) * 4 + c];
				l.rgba[((size_t)y * l.w + x) * 4 + c] = (sum + 2) / 4;
			}
	return l;
}

void flipRows(Level &l)
{
	for (int y = 0; y < l.h / 2; y++)
		std::swap_ranges(l.rgba.begin() + (size_t)y * l.w * 4, l.rgba.begin() + (size_t)(y + 1) * l.w * 4,
		                 l.rgba.begin() + (size_t)(l.h - 1 - y) * l.w * 4);
}

size_t astcSize(int w, int h) { return (size_t)((w + 3) / 4) * ((h + 3) / 4) * 16; }

} // namespace

// Rewrites one DDS held in memory. 0: *out is a malloc'd AS44 DDS of *out_size bytes
// (the caller frees it). 2: skipped, not a 2D DXT1/3/5 texture. 1: error.
// preset: 0 fast, 1 medium, 2 thorough. threads: astcenc worker threads, 1 or more.
extern "C" int ddsastc_convert(const uint8_t *in, size_t size, int flip, int halve, int preset,
                               unsigned threads, uint8_t **out, size_t *out_size)
{
	*out = nullptr;
	*out_size = 0;
	if (size < 128 || memcmp(in, "DDS ", 4)) return 2;
	const uint8_t *hd = in + 4;
	int h = rd32(hd + 8), w = rd32(hd + 12), mips = std::max(1u, rd32(hd + 24));
	uint32_t pfflags = rd32(hd + 76), fourcc = rd32(hd + 80), caps2 = rd32(hd + 108);
	if (!(pfflags & 4) || (caps2 & (0x200 | 0x200000))) return 2;  // not FourCC, or cube/volume
	int fmt = !memcmp(&fourcc, "DXT1", 4) ? 1 : !memcmp(&fourcc, "DXT3", 4) ? 2 : !memcmp(&fourcc, "DXT5", 4) ? 3 : 0;
	if (!fmt || w < 4 || h < 4) return 2;
	const int bsize = fmt == 1 ? 8 : 16;

	// how many top levels to drop (the engine's TextureDetail rule)
	int drop = 0;
	for (int s = std::min(w, h); drop < halve && s >= 512; s >>= 1) drop++;

	// where each source level starts; levels from 'drop' on are used while the file
	// holds them, then box filtered levels down to 1x1
	std::vector<size_t> offs;
	std::vector<std::pair<int, int>> dims;
	size_t off = 128;
	for (int i = 0, lw = w, lh = h; i < mips; i++, lw = std::max(1, lw / 2), lh = std::max(1, lh / 2)) {
		size_t sz = (size_t)((lw + 3) / 4) * ((lh + 3) / 4) * bsize;
		if (off + sz > size) break;
		offs.push_back(off);
		dims.push_back({lw, lh});
		off += sz;
	}
	if (offs.empty()) return 2;  // not even the top level is there
	const int firstSrc = drop, srcEnd = (int)offs.size();

	// the output's level sizes, known before encoding
	int tw = w, th = h;
	for (int i = 0; i < drop; i++) { tw = std::max(1, tw / 2); th = std::max(1, th / 2); }
	size_t total = 128;
	int nlevels = 0;
	for (int lw = tw, lh = th;; lw = std::max(1, lw / 2), lh = std::max(1, lh / 2)) {
		total += astcSize(lw, lh);
		nlevels++;
		if (lw == 1 && lh == 1) break;
	}

	if (threads < 1) threads = 1;
	const float quality = preset == 0 ? ASTCENC_PRE_FAST : preset == 2 ? ASTCENC_PRE_THOROUGH : ASTCENC_PRE_MEDIUM;
	astcenc_config cfg;
	if (astcenc_config_init(ASTCENC_PRF_LDR, 4, 4, 1, quality, 0, &cfg) != ASTCENC_SUCCESS) return 1;
	astcenc_context *ctx;
	if (astcenc_context_alloc(&cfg, threads, &ctx, nullptr) != ASTCENC_SUCCESS) return 1;
	const astcenc_swizzle swz{ASTCENC_SWZ_R, ASTCENC_SWZ_G, ASTCENC_SWZ_B, ASTCENC_SWZ_A};

	uint8_t *o = (uint8_t *)calloc(total, 1);
	if (!o) { astcenc_context_free(ctx); return 1; }
	memcpy(o, "DDS ", 4);
	wr32(o + 4, 124);
	wr32(o + 8, 0x1 | 0x2 | 0x4 | 0x1000 | 0x20000 | 0x80000);  // caps height width pixelformat mipmapcount linearsize
	wr32(o + 12, th);
	wr32(o + 16, tw);
	wr32(o + 20, (uint32_t)astcSize(tw, th));
	wr32(o + 28, nlevels);
	wr32(o + 32, w);  // dwReserved1[0..1]: the source size
	wr32(o + 36, h);
	wr32(o + 76, 32);
	wr32(o + 80, 4);  // DDPF_FOURCC
	memcpy(o + 84, "AS44", 4);
	wr32(o + 108, 0x1000 | 0x8 | 0x400000);  // texture, complex, mipmap

	// first level: the source's level 'drop', or its top halved when the file lacks it
	Level cur;
	int src = firstSrc;
	if (src < srcEnd) {
		cur = decode(in + offs[src], dims[src].first, dims[src].second, fmt);
		src++;
	} else {
		cur = decode(in + 128, w, h, fmt);
		for (int i = 0; i < drop; i++) cur = half(cur);
		src = srcEnd;
	}

	size_t at = 128;
	int rc = 0;
	for (int n = 0; n < nlevels; n++) {
		size_t sz = astcSize(cur.w, cur.h);
		if (flip) flipRows(cur);
		void *slice = cur.rgba.data();
		astcenc_image img{(unsigned)cur.w, (unsigned)cur.h, 1, ASTCENC_TYPE_U8, &slice};
		std::vector<astcenc_error> errs(threads, ASTCENC_SUCCESS);
		if (threads == 1) {
			errs[0] = astcenc_compress_image(ctx, &img, &swz, o + at, sz, 0);
		} else {
			std::vector<std::thread> ts;
			for (unsigned t = 0; t < threads; t++)
				ts.emplace_back([&, t] { errs[t] = astcenc_compress_image(ctx, &img, &swz, o + at, sz, t); });
			for (auto &t : ts) t.join();
		}
		astcenc_compress_reset(ctx);
		for (auto e : errs) if (e != ASTCENC_SUCCESS) { fprintf(stderr, "astcenc: %s\n", astcenc_get_error_string(e)); rc = 1; }
		if (rc) break;
		at += sz;
		if (n + 1 == nlevels) break;
		if (src < srcEnd) {
			cur = decode(in + offs[src], dims[src].first, dims[src].second, fmt);
			src++;
		} else {
			if (flip) flipRows(cur);  // back the right way up before filtering
			cur = half(cur);
		}
	}
	astcenc_context_free(ctx);
	if (rc) { free(o); return rc; }
	*out = o;
	*out_size = total;
	return 0;
}

#ifndef DDSASTC_NO_MAIN
int main(int argc, char **argv)
{
	if (argc < 3) { fprintf(stderr, "usage: ddsastc IN.dds OUT.dds [--flip] [--halve N] [--preset P]\n"); return 1; }
	bool flip = false; int halve = 0, preset = 1;
	for (int i = 3; i < argc; i++) {
		std::string a = argv[i];
		if (a == "--flip") flip = true;
		else if (a == "--halve" && i + 1 < argc) halve = atoi(argv[++i]);
		else if (a == "--preset" && i + 1 < argc) {
			std::string p = argv[++i];
			preset = p == "fast" ? 0 : p == "thorough" ? 2 : 1;
		}
	}
	FILE *f = fopen(argv[1], "rb");
	if (!f) { perror(argv[1]); return 1; }
	std::vector<uint8_t> in;
	uint8_t buf[1 << 16]; size_t n;
	while ((n = fread(buf, 1, sizeof buf, f)) > 0) in.insert(in.end(), buf, buf + n);
	fclose(f);
	const unsigned threads = std::max(1u, std::min(4u, std::thread::hardware_concurrency()));
	uint8_t *out; size_t outSize;
	int rc = ddsastc_convert(in.data(), in.size(), flip, halve, preset, threads, &out, &outSize);
	if (rc) return rc;
	f = fopen(argv[2], "wb");
	if (!f || fwrite(out, 1, outSize, f) != outSize || fclose(f)) { perror(argv[2]); free(out); return 1; }
	free(out);
	return 0;
}
#endif
