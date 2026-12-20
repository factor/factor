// Copyright (C) 2022-2024 nomennescio
// See https://factorcode.org/license.txt for BSD license.

#include "master.hpp"

namespace lib { namespace zstd {
  void zstd_lib::open() {
    if (handle)
      return;
    handle = factor::native_dlopen(ZSTD_LIB);
    if (!handle)
      factor::fatal_error(
          "Unable to find zstd library to open compressed image", 0);
    void* sym_decompress = factor::native_dlsym(handle, "ZSTD_decompress");
    void* sym_is_error = factor::native_dlsym(handle, "ZSTD_isError");
    void* sym_get_error_name = factor::native_dlsym(handle, "ZSTD_getErrorName");
    memcpy(&decompress, &sym_decompress, sizeof(decompress));
    memcpy(&is_error, &sym_is_error, sizeof(is_error));
    memcpy(&get_error_name, &sym_get_error_name, sizeof(get_error_name));
    if (!decompress || !is_error || !get_error_name)
      factor::fatal_error(
          "Unable to find zstd functions to open compressed image", 0);
  }

  void zstd_lib::close() {
    if (!handle)
      return;
    factor::native_dlclose(handle);
    handle = NULL;
  }
} }
