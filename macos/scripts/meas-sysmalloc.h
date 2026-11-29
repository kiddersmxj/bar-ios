// Measurement only (graphics.md, Phone memory budget): route the engine's mimalloc calls
// to the system malloc so MallocStackLogging and malloc_history see every allocation.
// Included by MemoryOverride.cpp after mimalloc.h when RECOIL_MEAS_SYSMALLOC is set.
#pragma once
#include <cstdlib>
#include <cstring>
#include <new>
#include <malloc/malloc.h>
static inline void* meas_al(size_t al, size_t n) { void* p = nullptr; if (al < sizeof(void*)) al = sizeof(void*); return posix_memalign(&p, al, n ? n : 1) == 0 ? p : nullptr; }
static inline void* meas_new(size_t n) { void* p = std::malloc(n ? n : 1); if (!p) throw std::bad_alloc(); return p; }
static inline void* meas_new_al(size_t n, size_t al) { void* p = meas_al(al, n); if (!p) throw std::bad_alloc(); return p; }
static inline void* meas_realloc_al(void* p, size_t n, size_t al) {
	if (!p) return meas_al(al, n);
	void* q = std::realloc(p, n);
	if (!q || (reinterpret_cast<uintptr_t>(q) % al) == 0) return q;
	void* r = meas_al(al, n); if (!r) return nullptr;
	std::memcpy(r, q, std::min(n, malloc_size(q))); std::free(q); return r;
}
#define mi_malloc(n) std::malloc(n)
#define mi_free(p) std::free(p)
#define mi_calloc(c, n) std::calloc(c, n)
#define mi_realloc(p, n) std::realloc(p, n)
#define mi_aligned_alloc(al, n) meas_al(al, n)
#define mi_realloc_aligned(p, n, al) meas_realloc_al(p, n, al)
#define mi_usable_size(p) malloc_size(p)
#define mi_new(n) meas_new(n)
#define mi_new_nothrow(n) std::malloc((n) ? (n) : 1)
#define mi_free_size(p, n) std::free(p)
#define mi_free_aligned(p, al) std::free(p)
#define mi_free_size_aligned(p, n, al) std::free(p)
#define mi_new_aligned(n, al) meas_new_al(n, al)
#define mi_new_aligned_nothrow(n, al) meas_al(al, n)
