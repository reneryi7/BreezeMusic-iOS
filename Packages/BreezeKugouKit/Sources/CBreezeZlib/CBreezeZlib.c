#include "CBreezeZlib.h"

#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

int32_t breeze_zlib_inflate_bounded(
    const uint8_t *input,
    size_t input_len,
    size_t max_output_bytes,
    uint8_t **out_buf,
    size_t *out_len
) {
    if (out_buf == NULL || out_len == NULL) {
        return Z_STREAM_ERROR;
    }
    *out_buf = NULL;
    *out_len = 0;

    if (input_len == 0) {
        return Z_OK;
    }
    if (input == NULL) {
        return Z_STREAM_ERROR;
    }
    if (max_output_bytes == 0) {
        return BREEZE_ZLIB_ERR_LIMIT_EXCEEDED;
    }

    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    int init_status = inflateInit(&stream);
    if (init_status != Z_OK) {
        return (int32_t)init_status;
    }

    const size_t chunk_size = 16384;
    uint8_t chunk[16384];

    size_t capacity = input_len < 4096 ? 4096 : (input_len > 65536 ? 65536 : input_len * 2);
    if (capacity > max_output_bytes) {
        capacity = max_output_bytes;
    }
    uint8_t *result = (uint8_t *)malloc(capacity);
    if (result == NULL) {
        inflateEnd(&stream);
        return Z_MEM_ERROR;
    }

    size_t total_out = 0;
    size_t in_offset = 0;
    int32_t final_status = Z_OK;

    for (;;) {
        if (stream.avail_in == 0 && in_offset < input_len) {
            size_t remaining = input_len - in_offset;
            uInt feed = remaining > (size_t)UINT_MAX ? UINT_MAX : (uInt)remaining;
            stream.next_in = (Bytef *)(input + in_offset);
            stream.avail_in = feed;
            in_offset += (size_t)feed;
        }

        stream.next_out = chunk;
        stream.avail_out = (uInt)chunk_size;

        int status = inflate(&stream, Z_NO_FLUSH);
        size_t produced = chunk_size - (size_t)stream.avail_out;

        if (produced > 0) {
            if (produced > max_output_bytes || total_out > max_output_bytes - produced) {
                final_status = BREEZE_ZLIB_ERR_LIMIT_EXCEEDED;
                break;
            }
            size_t required = total_out + produced;
            if (required > capacity) {
                size_t new_cap = capacity;
                while (new_cap < required) {
                    if (new_cap > max_output_bytes / 2) {
                        new_cap = max_output_bytes;
                        break;
                    }
                    new_cap *= 2;
                }
                if (new_cap < required) {
                    new_cap = required;
                }
                uint8_t *grown = (uint8_t *)realloc(result, new_cap);
                if (grown == NULL) {
                    final_status = Z_MEM_ERROR;
                    break;
                }
                result = grown;
                capacity = new_cap;
            }
            memcpy(result + total_out, chunk, produced);
            total_out += produced;
        }

        if (status == Z_STREAM_END) {
            final_status = Z_OK;
            break;
        }
        if (status != Z_OK) {
            if (status == Z_BUF_ERROR && stream.avail_in == 0 && in_offset >= input_len && produced == 0) {
                final_status = Z_OK;
                break;
            }
            final_status = (int32_t)status;
            break;
        }
    }

    inflateEnd(&stream);

    if (final_status != Z_OK) {
        free(result);
        return final_status;
    }

    *out_buf = result;
    *out_len = total_out;
    return Z_OK;
}

int32_t breeze_zlib_deflate(
    const uint8_t *input,
    size_t input_len,
    uint8_t **out_buf,
    size_t *out_len
) {
    if (out_buf == NULL || out_len == NULL) {
        return Z_STREAM_ERROR;
    }
    *out_buf = NULL;
    *out_len = 0;

    if (input_len > 0 && input == NULL) {
        return Z_STREAM_ERROR;
    }

    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    int init_status = deflateInit(&stream, Z_DEFAULT_COMPRESSION);
    if (init_status != Z_OK) {
        return (int32_t)init_status;
    }

    const size_t chunk_size = 16384;
    uint8_t chunk[16384];

    size_t capacity = input_len < 256 ? 256 : (input_len + 64);
    uint8_t *result = (uint8_t *)malloc(capacity);
    if (result == NULL) {
        deflateEnd(&stream);
        return Z_MEM_ERROR;
    }

    size_t total_out = 0;
    size_t in_offset = 0;
    int32_t final_status = Z_OK;

    for (;;) {
        if (stream.avail_in == 0 && in_offset < input_len) {
            size_t remaining = input_len - in_offset;
            uInt feed = remaining > (size_t)UINT_MAX ? UINT_MAX : (uInt)remaining;
            stream.next_in = (Bytef *)(input + in_offset);
            stream.avail_in = feed;
            in_offset += (size_t)feed;
        }

        int flush = (in_offset >= input_len) ? Z_FINISH : Z_NO_FLUSH;
        stream.next_out = chunk;
        stream.avail_out = (uInt)chunk_size;

        int status = deflate(&stream, flush);
        size_t produced = chunk_size - (size_t)stream.avail_out;

        if (produced > 0) {
            size_t required = total_out + produced;
            if (required > capacity) {
                size_t new_cap = capacity;
                while (new_cap < required) {
                    new_cap *= 2;
                }
                uint8_t *grown = (uint8_t *)realloc(result, new_cap);
                if (grown == NULL) {
                    final_status = Z_MEM_ERROR;
                    break;
                }
                result = grown;
                capacity = new_cap;
            }
            memcpy(result + total_out, chunk, produced);
            total_out += produced;
        }

        if (status == Z_STREAM_END) {
            final_status = Z_OK;
            break;
        }
        if (status != Z_OK) {
            final_status = (int32_t)status;
            break;
        }
    }

    deflateEnd(&stream);

    if (final_status != Z_OK) {
        free(result);
        return final_status;
    }

    *out_buf = result;
    *out_len = total_out;
    return Z_OK;
}

void breeze_zlib_free(uint8_t *buf) {
    if (buf != NULL) {
        free(buf);
    }
}
