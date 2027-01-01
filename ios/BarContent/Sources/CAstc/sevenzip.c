// Reads .sd7 map archives with the LZMA SDK's 7z decoder (vendor/lzma, public domain),
// the same way the engine's CSevenZipArchive does: one decoded block held at a time.
#include "Precomp.h"

#include <stdlib.h>
#include <string.h>

#include "7z.h"
#include "7zAlloc.h"
#include "7zCrc.h"
#include "7zFile.h"

#include "bar_astc.h"

#define LOOK_BUF (1 << 18)

struct bar7z {
	CFileInStream file;
	CLookToRead2 look;
	CSzArEx db;
	ISzAlloc alloc, allocTemp;
	UInt32 blockIndex;
	Byte *outBuffer;
	size_t outSize;
};

static void crcReady(void)
{
	static int ready = 0;
	if (!ready) { CrcGenerateTable(); ready = 1; }
}

uint32_t bar_crc32(uint32_t crc, const void *data, size_t size)
{
	crcReady();
	return CRC_GET_DIGEST(CrcUpdate(crc ^ 0xFFFFFFFF, data, size));
}

bar7z *bar7z_open(const char *path)
{
	crcReady();
	bar7z *a = calloc(1, sizeof *a);
	if (!a) return NULL;
	a->alloc.Alloc = SzAlloc; a->alloc.Free = SzFree;
	a->allocTemp.Alloc = SzAllocTemp; a->allocTemp.Free = SzFreeTemp;
	a->blockIndex = 0xFFFFFFFF;
	if (InFile_Open(&a->file.file, path)) { free(a); return NULL; }
	FileInStream_CreateVTable(&a->file);
	a->file.wres = 0;
	LookToRead2_CreateVTable(&a->look, False);
	a->look.buf = ISzAlloc_Alloc(&a->alloc, LOOK_BUF);
	if (!a->look.buf) { File_Close(&a->file.file); free(a); return NULL; }
	a->look.bufSize = LOOK_BUF;
	a->look.realStream = &a->file.vt;
	LookToRead2_INIT(&a->look)
	SzArEx_Init(&a->db);
	if (SzArEx_Open(&a->db, &a->look.vt, &a->alloc, &a->allocTemp) != SZ_OK) {
		SzArEx_Free(&a->db, &a->alloc);
		ISzAlloc_Free(&a->alloc, a->look.buf);
		File_Close(&a->file.file);
		free(a);
		return NULL;
	}
	return a;
}

void bar7z_close(bar7z *a)
{
	if (!a) return;
	if (a->outBuffer) ISzAlloc_Free(&a->alloc, a->outBuffer);
	SzArEx_Free(&a->db, &a->alloc);
	ISzAlloc_Free(&a->alloc, a->look.buf);
	File_Close(&a->file.file);
	free(a);
}

uint32_t bar7z_count(const bar7z *a) { return a->db.NumFiles; }
int bar7z_is_dir(const bar7z *a, uint32_t i) { return SzArEx_IsDir(&a->db, i) ? 1 : 0; }
uint64_t bar7z_size(const bar7z *a, uint32_t i) { return SzArEx_GetFileSize(&a->db, i); }

uint64_t bar7z_largest_block(const bar7z *a)
{
	uint64_t m = 0;
	for (UInt32 f = 0; f < a->db.db.NumFolders; f++) {
		uint64_t s = SzAr_GetFolderUnpackSize(&a->db.db, f);
		if (s > m) m = s;
	}
	return m;
}

// UTF-16 to UTF-8, as the engine's SevenZipArchive.cpp converts names.
size_t bar7z_name(const bar7z *a, uint32_t i, char *buf, size_t cap)
{
	size_t len = SzArEx_GetFileNameUtf16(&a->db, i, NULL);  // with the terminating 0
	if (len == 0 || len > 4096) return 0;
	UInt16 *u = malloc(len * sizeof(UInt16));
	if (!u) return 0;
	SzArEx_GetFileNameUtf16(&a->db, i, u);
	size_t n = 0, p = 0, end = len - 1;
	int ok = 1;
	while (p < end) {
		uint32_t v = u[p++];
		if (v >= 0xD800 && v < 0xE000) {
			if (v >= 0xDC00 || p == end) { ok = 0; break; }
			uint32_t c2 = u[p++];
			if (c2 < 0xDC00 || c2 >= 0xE000) { ok = 0; break; }
			v = (((v - 0xD800) << 10) | (c2 - 0xDC00)) + 0x10000;
		}
		char tmp[4]; int k;
		if (v < 0x80) { tmp[0] = (char)v; k = 1; }
		else if (v < 0x800) { tmp[0] = (char)(0xC0 | v >> 6); tmp[1] = (char)(0x80 | (v & 0x3F)); k = 2; }
		else if (v < 0x10000) { tmp[0] = (char)(0xE0 | v >> 12); tmp[1] = (char)(0x80 | ((v >> 6) & 0x3F)); tmp[2] = (char)(0x80 | (v & 0x3F)); k = 3; }
		else { tmp[0] = (char)(0xF0 | v >> 18); tmp[1] = (char)(0x80 | ((v >> 12) & 0x3F)); tmp[2] = (char)(0x80 | ((v >> 6) & 0x3F)); tmp[3] = (char)(0x80 | (v & 0x3F)); k = 4; }
		if (n + k + 1 > cap) { ok = 0; break; }
		memcpy(buf + n, tmp, k);
		n += k;
	}
	free(u);
	if (!ok) return 0;
	buf[n] = 0;
	return n;
}

int bar7z_extract(bar7z *a, uint32_t i, const uint8_t **data, size_t *size)
{
	size_t offset = 0, processed = 0;
	SRes r = SzArEx_Extract(&a->db, &a->look.vt, i, &a->blockIndex, &a->outBuffer, &a->outSize,
	                        &offset, &processed, &a->alloc, &a->allocTemp);
	if (r != SZ_OK) return (int)r;
	*data = a->outBuffer ? a->outBuffer + offset : (const uint8_t *)"";
	*size = processed;
	return 0;
}
