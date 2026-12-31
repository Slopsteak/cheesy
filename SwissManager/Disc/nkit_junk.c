//  Junk generator: ported from Dolphin's LaggedFibonacciGenerator.cpp (CC0-1.0), with the disc
//  seed from lfg.rs in nod (MIT License, Copyright 2021 Luke Street).
//  Gap block test: ported from Gaps.cs in Nanook's NKit (MIT License, Copyright (c) 2019 Nanook).
#include "nkit_junk.h"
#include <string.h>

// MARK: Junk generator

enum { LFG_K = 521, LFG_J = 32, SEED_WORDS = 17, SECTOR_SIZE = 0x8000, BLOCK_SIZE = 0x40000 };

static void lfg_forward(uint32_t *state) {
    for (int i = 0; i < LFG_J; i++) state[i] ^= state[i + LFG_K - LFG_J];
    for (int i = LFG_J; i < LFG_K; i++) state[i] ^= state[i - LFG_J];
}

/// Expands the seed in the first SEED_WORDS words, leaving `state` ready to be copied out as bytes.
static void lfg_init(uint32_t *state) {
    for (int i = SEED_WORDS; i < LFG_K; i++)
        state[i] = (state[i - 17] << 23) ^ (state[i - 16] >> 9) ^ state[i - 1];
    // The second byte of each word is taken from bit 18, not 16. Doing that and the byte swap
    // here means output is a plain copy.
    for (int i = 0; i < LFG_K; i++)
        state[i] = __builtin_bswap32((state[i] & 0xFF00FFFFu) | ((state[i] >> 2) & 0x00FF0000u));
    for (int i = 0; i < 4; i++) lfg_forward(state);
}

/// The seed mastering tools used for one 32 KiB sector, from the disc's ID and number.
static void disc_seed(uint32_t *state, const uint8_t *id, uint8_t disc, uint32_t sector) {
    const uint32_t mixed = (uint32_t)id[2] << 24 | (uint32_t)id[1] << 16
        | (uint32_t)(uint8_t)(id[3] + id[2]) << 8 | (uint8_t)(id[0] + id[1]);
    uint32_t n = ((mixed ^ disc) * 0x260BCD5u) ^ (sector * 0x1EF29123u);
    for (int i = 0; i < SEED_WORDS; i++) {
        state[i] = 0;
        for (int bit = 0; bit < 32; bit++) {
            n = n * 0x5D588B65u + 1;
            state[i] = (state[i] >> 1) | (n & 0x80000000u);
        }
    }
    state[16] ^= (state[0] >> 9) ^ (state[16] << 23);
}

void nkit_junk_fill(const uint8_t *id, uint8_t disc, uint32_t block, uint64_t junk_length, uint8_t *out) {
    uint32_t state[LFG_K];
    for (uint32_t s = 0; s < BLOCK_SIZE / SECTOR_SIZE; s++) {
        uint8_t *dst = out + s * SECTOR_SIZE;
        size_t left = SECTOR_SIZE;
        disc_seed(state, id, disc, block * (BLOCK_SIZE / SECTOR_SIZE) + s);
        lfg_init(state);
        while (left > sizeof state) {
            memcpy(dst, state, sizeof state);
            dst += sizeof state;
            left -= sizeof state;
            lfg_forward(state);
        }
        memcpy(dst, state, left);
    }
    const uint64_t start = (uint64_t)block * BLOCK_SIZE;
    const uint64_t valid = junk_length > start ? junk_length - start : 0;
    if (valid < BLOCK_SIZE) memset(out + valid, 0, BLOCK_SIZE - valid);
}

// MARK: Gap block test

int nkit_classify_block(const uint8_t *buf, const uint8_t *junk, int s, int e, int64_t nulls, int is_gap_start) {
    int t = s;
    const uint8_t first = buf[s];
    while (t < e && buf[t] == first) t++;
    const int uniform = t == e;
    if (t < s + 0x20) {
        int64_t leading = (is_gap_start && s == 0) ? nulls : 0;
        t = s;
        while (t < e && leading > 0) {
            if (buf[t] != 0) break;
            leading--;
            t++;
        }
        if (leading == 0 || t == e) {
            if (t < e && memcmp(buf + t, junk + t, (size_t)(e - t)) != 0) t = s;  // mismatch somewhere
            else t = e;
        }
    }
    if (t != e) return 2;
    if (!uniform || (first == 0 && (int64_t)(t - s) <= nulls)) return 0;
    return 1;
}

void nkit_classify_chunk(const uint8_t *buf, const uint8_t *junk, int len, int64_t nulls, int is_gap_start, uint8_t *results) {
    for (int s = 0, i = 0; s < len; s += 0x100, i++) {
        int e = s + 0x100 < len ? s + 0x100 : len;
        results[i] = (uint8_t)nkit_classify_block(buf, junk, s, e, nulls, is_gap_start);
    }
}
