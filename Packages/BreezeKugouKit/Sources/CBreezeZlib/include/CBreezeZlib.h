#ifndef BREEZE_ZLIB_H
#define BREEZE_ZLIB_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Returned when inflated payload exceeds the caller-provided max_output_bytes cap.
#define BREEZE_ZLIB_ERR_LIMIT_EXCEEDED (-10001)

/// Deterministic bounded RFC 1950 zlib inflate backed by system libz.
/// On success (return value == 0), *out_buf points to a malloc'd buffer of *out_len bytes
/// that the caller must release with breeze_zlib_free().
int32_t breeze_zlib_inflate_bounded(
    const uint8_t *input,
    size_t input_len,
    size_t max_output_bytes,
    uint8_t **out_buf,
    size_t *out_len
);

/// Deterministic RFC 1950 zlib deflate (default compression level) backed by system libz.
/// On success (return value == 0), *out_buf points to a malloc'd buffer of *out_len bytes
/// that the caller must release with breeze_zlib_free().
int32_t breeze_zlib_deflate(
    const uint8_t *input,
    size_t input_len,
    uint8_t **out_buf,
    size_t *out_len
);

/// Releases memory allocated by breeze_zlib_inflate_bounded or breeze_zlib_deflate.
void breeze_zlib_free(uint8_t *buf);

#ifdef __cplusplus
}
#endif

#endif /* BREEZE_ZLIB_H */
