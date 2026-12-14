#define SENTENCEPIECE_BRIDGE_EXPORTS
#include "sentencepiece_bridge.h"

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

#include <sentencepiece_processor.h>

namespace {

struct SpBridgeContext {
  sentencepiece::SentencePieceProcessor processor;
  std::string last_error;
};

thread_local std::string g_last_global_error;

char* DuplicateCString(const std::string& value) {
  char* buf = static_cast<char*>(std::malloc(value.size() + 1));
  if (!buf) {
    return nullptr;
  }
  std::memcpy(buf, value.data(), value.size());
  buf[value.size()] = '\0';
  return buf;
}

bool ReadFileBytes(const char* utf8_path, std::string* out_bytes, std::string* err) {
  if (!utf8_path || utf8_path[0] == '\0') {
    *err = "Empty model path.";
    return false;
  }

#ifdef _WIN32
  int wide_len = MultiByteToWideChar(CP_UTF8, 0, utf8_path, -1, nullptr, 0);
  if (wide_len <= 0) {
    *err = "Failed to convert UTF-8 model path to UTF-16.";
    return false;
  }
  std::wstring wide_path(static_cast<size_t>(wide_len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8_path, -1, wide_path.data(), wide_len);
  std::ifstream file(wide_path.c_str(), std::ios::binary | std::ios::ate);
#else
  std::ifstream file(utf8_path, std::ios::binary | std::ios::ate);
#endif

  if (!file.is_open()) {
    *err = std::string("Unable to open SentencePiece model file: ") + utf8_path;
    return false;
  }

  const std::streamsize size = file.tellg();
  if (size <= 0) {
    *err = "SentencePiece model file is empty.";
    return false;
  }
  file.seekg(0, std::ios::beg);

  out_bytes->resize(static_cast<size_t>(size));
  if (!file.read(out_bytes->data(), size)) {
    *err = "Failed to read SentencePiece model bytes.";
    return false;
  }
  return true;
}

}  // namespace

extern "C" {

SP_API void* sp_create(const char* model_path) {
  auto ctx = std::make_unique<SpBridgeContext>();
  std::string serialized;
  std::string io_err;
  if (!ReadFileBytes(model_path, &serialized, &io_err)) {
    g_last_global_error = io_err;
    return nullptr;
  }

  // LoadFromSerializedProto avoids non-ASCII path issues across platforms.
  const auto status = ctx->processor.LoadFromSerializedProto(serialized);
  if (!status.ok()) {
    g_last_global_error = status.ToString();
    return nullptr;
  }

  g_last_global_error.clear();
  return ctx.release();
}

SP_API void sp_destroy(void* handle) {
  if (!handle) {
    return;
  }
  auto* ctx = static_cast<SpBridgeContext*>(handle);
  delete ctx;
}

SP_API int32_t sp_encode_ids(
    void* handle,
    const char* text,
    int32_t* out_ids,
    int32_t max_len) {
  if (!handle || !text) {
    g_last_global_error = "Invalid handle or text pointer passed to sp_encode_ids.";
    return -1;
  }
  auto* ctx = static_cast<SpBridgeContext*>(handle);
  std::vector<int> ids;
  const auto status = ctx->processor.Encode(std::string(text), &ids);
  if (!status.ok()) {
    ctx->last_error = status.ToString();
    return -1;
  }

  const int32_t total = static_cast<int32_t>(ids.size());
  if (out_ids != nullptr && max_len > 0) {
    const int32_t count = std::min(total, max_len);
    for (int32_t i = 0; i < count; ++i) {
      out_ids[i] = static_cast<int32_t>(ids[static_cast<size_t>(i)]);
    }
  }
  return total;
}

SP_API char* sp_decode_ids(
    void* handle,
    const int32_t* ids,
    int32_t len) {
  if (!handle) {
    g_last_global_error = "Invalid handle passed to sp_decode_ids.";
    return nullptr;
  }
  auto* ctx = static_cast<SpBridgeContext*>(handle);
  if (len <= 0 || ids == nullptr) {
    return DuplicateCString("");
  }

  std::vector<int> vec(static_cast<size_t>(len));
  for (int32_t i = 0; i < len; ++i) {
    vec[static_cast<size_t>(i)] = static_cast<int>(ids[i]);
  }

  std::string decoded;
  const auto status = ctx->processor.Decode(vec, &decoded);
  if (!status.ok()) {
    ctx->last_error = status.ToString();
    return nullptr;
  }

  return DuplicateCString(decoded);
}

SP_API int32_t sp_piece_to_id(void* handle, const char* piece) {
  if (!handle || !piece) {
    return -1;
  }
  auto* ctx = static_cast<SpBridgeContext*>(handle);
  return static_cast<int32_t>(ctx->processor.PieceToId(std::string(piece)));
}

SP_API char* sp_id_to_piece(void* handle, int32_t id) {
  if (!handle) {
    return nullptr;
  }
  auto* ctx = static_cast<SpBridgeContext*>(handle);
  return DuplicateCString(ctx->processor.IdToPiece(static_cast<int>(id)));
}

SP_API int32_t sp_vocab_size(void* handle) {
  if (!handle) {
    return -1;
  }
  auto* ctx = static_cast<SpBridgeContext*>(handle);
  return static_cast<int32_t>(ctx->processor.GetPieceSize());
}

SP_API const char* sp_last_error(void* handle) {
  if (!handle) {
    return g_last_global_error.c_str();
  }
  auto* ctx = static_cast<SpBridgeContext*>(handle);
  return ctx->last_error.c_str();
}

SP_API void sp_free_string(char* str) {
  if (str) {
    std::free(str);
  }
}

}  // extern "C"
