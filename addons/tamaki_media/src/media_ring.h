// Shared ABI between the tamaki_media helper process and the Godot consumer.
// All multi-byte fields are native-endian x86_64 POD; both sides are built for
// the same platform. Cross-process visibility uses GCC/Clang __atomic builtins.
#ifndef TAMAKI_MEDIA_RING_H
#define TAMAKI_MEDIA_RING_H

#include <cstdint>

static const uint32_t TMED_MAGIC = 0x544D4544u; // 'TMED'
static const uint32_t TMED_VERSION = 1u;
static const uint32_t TMED_SLOT_COUNT = 4u;
static const uint32_t TMED_FORMAT_RGBA8 = 1u;
static const uint32_t TMED_FLAG_HW = 1u << 0;
static const uint32_t TMED_FLAG_EOF = 1u << 1;
static const uint32_t TMED_FLAG_LOOP = 1u << 2;
static const uint32_t TMED_FLAG_PAUSED = 1u << 3;

static const uint32_t TMED_SLOT_EMPTY = 0u;
static const uint32_t TMED_SLOT_WRITING = 1u;
static const uint32_t TMED_SLOT_READY = 2u;

struct TmedSlotMeta {
	uint64_t seq;
	uint64_t pts_ms;
	uint32_t generation;
	uint32_t state;
	uint64_t reserved;
};

struct TmedRingHeader {
	uint32_t magic;
	uint32_t version;
	uint32_t header_size;
	uint32_t data_offset;
	uint32_t width;
	uint32_t height;
	uint32_t slot_count;
	uint32_t slot_stride;   // bytes between slots, 64-byte aligned
	uint32_t pixel_format;  // TMED_FORMAT_RGBA8
	uint32_t generation;
	uint32_t latest_slot;
	uint32_t flags;
	uint64_t latest_seq;
	int64_t latest_pts_ms;
	uint64_t duration_ms;
	int64_t position_ms;
	uint64_t reserved0;
	TmedSlotMeta slots[TMED_SLOT_COUNT];
};

static inline uint32_t tmed_align_u32(uint32_t v, uint32_t a) {
	return (v + a - 1u) / a * a;
}

static inline uint32_t tmed_slot_stride(uint32_t width, uint32_t height) {
	return tmed_align_u32(width * height * 4u, 64u);
}

static inline uint32_t tmed_data_offset() {
	return tmed_align_u32(static_cast<uint32_t>(sizeof(TmedRingHeader)), 64u);
}

static inline uint32_t tmed_load_u32(const uint32_t *p) {
	return __atomic_load_n(p, __ATOMIC_ACQUIRE);
}
static inline void tmed_store_u32(uint32_t *p, uint32_t v) {
	__atomic_store_n(p, v, __ATOMIC_RELEASE);
}
static inline uint64_t tmed_load_u64(const uint64_t *p) {
	return __atomic_load_n(p, __ATOMIC_ACQUIRE);
}
static inline void tmed_store_u64(uint64_t *p, uint64_t v) {
	__atomic_store_n(p, v, __ATOMIC_RELEASE);
}
static inline int64_t tmed_load_i64(const int64_t *p) {
	return __atomic_load_n(p, __ATOMIC_ACQUIRE);
}
static inline void tmed_store_i64(int64_t *p, int64_t v) {
	__atomic_store_n(p, v, __ATOMIC_RELEASE);
}

#endif
