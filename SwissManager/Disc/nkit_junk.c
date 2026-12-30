//  Ported from Nanook's NKit (JunkStream.cs and Gaps.cs), MIT License, Copyright (c) 2019 Nanook.
#include "nkit_junk.h"
#include <string.h>

static void advance(uint32_t *st) {
    for (int k = 0; k < 0x20; k++) st[k] ^= st[k + 0x1E9];
    for (int k = 0x20; k < 0x209; k++) st[k] ^= st[k - 0x20];
}

static void seed(uint32_t sample, uint32_t *st) {
    uint32_t num = 0;
    for (int k = 0; k < 0x11; k++) {
        for (int i = 0; i < 0x20; i++) {
            sample *= 0x5D588B65u;
            sample += 1;
            num = (num >> 1) | (sample & 0x80000000u);
        }
        st[k] = num;
    }
    st[0x10] ^= (st[0] >> 9) ^ (st[0x10] << 0x17);
    for (int k = 1; k < 0x1F9; k++)
        st[k + 0x10] = (st[k - 1] << 0x17) ^ (st[k] >> 9) ^ st[k + 15];
    for (int i = 0; i < 3; i++) advance(st);
}

void nkit_junk_fill(const uint8_t *id, uint8_t disc, uint32_t block, uint64_t junk_length, uint8_t *out) {
    uint32_t st[0x209];
    const uint32_t id0 = id[0], id1 = id[1], id2 = id[2], id3 = id[3];
    const uint32_t base = (((id2 << 8) | id1) << 16) | ((id3 + id2) << 8) | (id0 + id1);
    uint32_t b = (block * 8u) * 0x1EF29123u;
    int n = 0;
    for (int i = 0; i < 0x40000; i += 4) {
        if ((i & 0x7FFF) == 0) {
            seed(((base ^ disc) * 0x260BCD5u) ^ b, st);
            n = 520;
            b += 0x1EF29123u;
        }
        n++;
        if (n == 0x209) {
            advance(st);
            n = 0;
        }
        const uint32_t v = st[n];
        out[i] = (uint8_t)(v >> 24);
        out[i + 1] = (uint8_t)(v >> 18);  // sic: 18, not 16
        out[i + 2] = (uint8_t)(v >> 8);
        out[i + 3] = (uint8_t)v;
    }
    const uint64_t start = (uint64_t)block * 0x40000u;
    if (start + 0x40000u > junk_length) {
        uint64_t valid = junk_length > start ? junk_length - start : 0;
        memset(out + valid, 0, 0x40000u - valid);
    }
}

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
