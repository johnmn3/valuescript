/* kostya-base64 — Track 2 port of vs/bench/kostya/base64.js.
 * Lane C. Variant: rules-faithful to the original's computation
 * (see ../README.md for the two documented deviations).
 * REFERENCE for this row.
 *
 * Buffer of SIZE bytes (default 131072, the original's STR_SIZE)
 * filled from the lane's xorshift32 stream (seed 0x9E3779B9, low
 * byte of each draw). REPS rounds (default 8192, the original's
 * TRIES): encode the buffer, decode the encoding, accumulate the
 * total lengths. Print the totals and FNV-1a/64 hashes of the
 * last round's encoded text and decoded bytes.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

static const char ALPHABET[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static char decode_val(char c) {
    if (c >= 'A' && c <= 'Z') return (char)(c - 'A');
    if (c >= 'a' && c <= 'z') return (char)(c - 'a' + 26);
    if (c >= '0' && c <= '9') return (char)(c - '0' + 52);
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1; /* '=' padding or anything else */
}

static size_t encode(const unsigned char *in, size_t n, char *out) {
    size_t o = 0;
    for (size_t i = 0; i < n; i += 3) {
        uint32_t b0 = in[i];
        uint32_t b1 = i + 1 < n ? in[i + 1] : 0;
        uint32_t b2 = i + 2 < n ? in[i + 2] : 0;
        out[o++] = ALPHABET[b0 >> 2];
        out[o++] = ALPHABET[((b0 & 3) << 4) | (b1 >> 4)];
        out[o++] = i + 1 < n ? ALPHABET[((b1 & 15) << 2) | (b2 >> 6)] : '=';
        out[o++] = i + 2 < n ? ALPHABET[b2 & 63] : '=';
    }
    out[o] = '\0';
    return o;
}

static size_t decode(const char *in, size_t n, unsigned char *out) {
    size_t o = 0;
    for (size_t i = 0; i < n; i += 4) {
        uint32_t v0 = (uint32_t)decode_val(in[i]);
        uint32_t v1 = (uint32_t)decode_val(in[i + 1]);
        uint32_t v2 = in[i + 2] == '=' ? 0 : (uint32_t)decode_val(in[i + 2]);
        uint32_t v3 = in[i + 3] == '=' ? 0 : (uint32_t)decode_val(in[i + 3]);
        out[o++] = (unsigned char)((v0 << 2) | (v1 >> 4));
        if (in[i + 2] != '=') out[o++] = (unsigned char)((v1 << 4) | (v2 >> 2));
        if (in[i + 3] != '=') out[o++] = (unsigned char)((v2 << 6) | v3);
    }
    return o;
}

static uint64_t fnv1a(const unsigned char *p, size_t n) {
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0; i < n; i++) {
        h ^= p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

int main(int argc, char **argv) {
    size_t size = argc > 1 ? strtoul(argv[1], NULL, 10) : 131072;
    long reps = argc > 2 ? atol(argv[2]) : 8192;

    unsigned char *buf = (unsigned char *)malloc(size);
    uint32_t s = 0x9E3779B9u;
    for (size_t i = 0; i < size; i++) {
        s ^= s << 13; s ^= s >> 17; s ^= s << 5;
        buf[i] = (unsigned char)(s & 0xFF);
    }

    size_t enc_cap = ((size + 2) / 3) * 4 + 1;
    char *enc = (char *)malloc(enc_cap);
    unsigned char *dec = (unsigned char *)malloc(size + 8);

    long long s_encoded = 0, s_decoded = 0;
    size_t enc_len = 0, dec_len = 0;
    for (long r = 0; r < reps; r++) {
        enc_len = encode(buf, size, enc);
        s_encoded += (long long)enc_len;
        dec_len = decode(enc, enc_len, dec);
        s_decoded += (long long)dec_len;
    }

    printf("sums %lld %lld\n", s_encoded, s_decoded);
    printf("encoded %zu %016llx\n", enc_len,
           (unsigned long long)fnv1a((const unsigned char *)enc, enc_len));
    printf("decoded %zu %016llx\n", dec_len,
           (unsigned long long)fnv1a(dec, dec_len));
    printf("input %016llx\n", (unsigned long long)fnv1a(buf, size));
    printf("head %.64s\n", enc);
    printf("tail %s\n", enc + (enc_len > 16 ? enc_len - 16 : 0));
    free(buf); free(enc); free(dec);
    return 0;
}
