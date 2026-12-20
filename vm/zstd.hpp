// Copyright (C) 2022-2024 nomennescio
// See https://factorcode.org/license.txt for BSD license.

namespace lib { namespace zstd {
  struct zstd_lib {
    void* handle = NULL;

    size_t (*decompress)(void* dst, size_t dst_capacity, const void* src,
                         size_t compressed_size) = NULL;
    unsigned (*is_error)(size_t code) = NULL;
    const char* (*get_error_name)(size_t code) = NULL;

    ~zstd_lib() { close(); }
    void open();
    void close();
  };
} }
