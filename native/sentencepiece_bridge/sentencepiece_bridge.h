#ifndef POLYVOICE_SENTENCEPIECE_BRIDGE_H
#define POLYVOICE_SENTENCEPIECE_BRIDGE_H

#include <stdint.h>

#ifdef _WIN32
  #ifdef SENTENCEPIECE_BRIDGE_EXPORTS
    #define SP_API __declspec(dllexport)
  #else
    #define SP_API __declspec(dllimport)
  #endif
#else
  #define SP_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Loads a SentencePiece .model file from [model_path] (UTF-8 encoded).
 * Returns an opaque handle on success, or NULL on failure.
 */
SP_API void* sp_create(const char* model_path);

/**
 * Destroys a handle created by [sp_create]. Safe to call with NULL.
 */
SP_API void sp_destroy(void* handle);

/**
 * Encodes UTF-8 [text] into raw SentencePiece IDs.
 *
 * If [out_ids] is NULL or [max_len] <= 0, returns the required number of tokens
 * without writing to [out_ids].
 * Otherwise writes up to [max_len] IDs into [out_ids] and returns the total
 * token count (which may exceed [max_len] if truncated).
 * Returns -1 on error.
 */
SP_API int32_t sp_encode_ids(
    void* handle,
    const char* text,
    int32_t* out_ids,
    int32_t max_len);

/**
 * Decodes an array of raw SentencePiece IDs into a newly allocated UTF-8 string.
 * Caller MUST free the returned pointer with [sp_free_string].
 * Returns NULL on error.
 */
SP_API char* sp_decode_ids(
    void* handle,
    const int32_t* ids,
    int32_t len);

/**
 * Maps a single piece string to its raw SentencePiece ID.
 * Returns -1 on error.
 */
SP_API int32_t sp_piece_to_id(void* handle, const char* piece);

/**
 * Maps a raw SentencePiece ID to its piece string.
 * Caller MUST free the returned pointer with [sp_free_string].
 */
SP_API char* sp_id_to_piece(void* handle, int32_t id);

/**
 * Returns the vocabulary size of the loaded SentencePiece model, or -1 on error.
 */
SP_API int32_t sp_vocab_size(void* handle);

/**
 * Returns the last error message associated with [handle] (or global error if NULL).
 * Do NOT free this pointer; it remains valid until the next bridge call on the handle.
 */
SP_API const char* sp_last_error(void* handle);

/**
 * Frees a UTF-8 string returned by [sp_decode_ids] or [sp_id_to_piece].
 */
SP_API void sp_free_string(char* str);

#ifdef __cplusplus
}
#endif

#endif // POLYVOICE_SENTENCEPIECE_BRIDGE_H
