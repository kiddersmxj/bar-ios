// The phone's texture converter (docs/graphics.md, Textures converted on the phone):
// ddsastc from content/astc, and a small reader for .sd7 map archives.
#ifndef BAR_ASTC_H
#define BAR_ASTC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Rewrites one DXT1/3/5 DDS held in memory as an AS44 (ASTC 4x4) DDS, as the
/// ddsastc tool does. 0: *out is malloc'd, *out_size bytes, the caller frees it.
/// 2: skipped, not a 2D DXT texture. 1: error. preset: 0 fast, 1 medium, 2 thorough.
int ddsastc_convert(const uint8_t *in, size_t size, int flip, int halve, int preset,
                    unsigned threads, uint8_t **out, size_t *out_size);

/// CRC-32 as zip uses it, continuing from crc (0 to start).
uint32_t bar_crc32(uint32_t crc, const void *data, size_t size);

/// A .sd7 (7z) archive open for reading, as the engine reads map archives.
typedef struct bar7z bar7z;

/// NULL when the file is not a 7z archive or cannot be read.
bar7z *bar7z_open(const char *path);
void bar7z_close(bar7z *a);
uint32_t bar7z_count(const bar7z *a);
int bar7z_is_dir(const bar7z *a, uint32_t i);
uint64_t bar7z_size(const bar7z *a, uint32_t i);
/// The entry's name as UTF-8 into buf (NUL terminated); its length, or 0 when it
/// does not fit or is not valid UTF-16.
size_t bar7z_name(const bar7z *a, uint32_t i, char *buf, size_t cap);
/// The entry's bytes, valid until the next extract or close. Entries in one solid
/// block come from one decoded buffer, so read them in index order. 0 on success.
int bar7z_extract(bar7z *a, uint32_t i, const uint8_t **data, size_t *size);
/// The largest decoded block: memory one extract may hold.
uint64_t bar7z_largest_block(const bar7z *a);

#ifdef __cplusplus
}
#endif

#endif
