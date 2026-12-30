//  Hot loops for NKit conversion, kept in C so they stay fast in Debug builds too
//  (this file is compiled with -O3, see the project's per-file compiler flags).
#ifndef NKIT_JUNK_H
#define NKIT_JUNK_H

#include <stdint.h>

/// Fills `out` (0x40000 bytes) with the GameCube junk for block `block` of a disc whose
/// junk is generated from `id` (4 bytes) and `disc`; bytes at or past `junk_length` are 0.
void nkit_junk_fill(const uint8_t *id, uint8_t disc, uint32_t block, uint64_t junk_length, uint8_t *out);

/// NKit's gap block test for buf[s..<e]: 0 = junk, 1 = one repeated byte, 2 = keep as is.
int nkit_classify_block(const uint8_t *buf, const uint8_t *junk, int s, int e, int64_t nulls, int is_gap_start);

/// Runs `nkit_classify_block` on every 256-byte block of buf[0..<len] (junk at the same
/// offsets in `junk`), storing one result per block in `results`.
void nkit_classify_chunk(const uint8_t *buf, const uint8_t *junk, int len, int64_t nulls, int is_gap_start, uint8_t *results);

#endif
