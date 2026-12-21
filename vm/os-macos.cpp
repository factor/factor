#include <mach/mach_time.h>
#include <mach-o/dyld.h>
#include <sys/utsname.h>
#include <unistd.h>
#include <stdio.h>

#include "master.hpp"

namespace factor {

static std::string resolve_executable_path() {
  uint32_t size = 1024;
  std::vector<char> executable(size);
  if (_NSGetExecutablePath(executable.data(), &size) != 0) {
    executable.resize(size);
    if (_NSGetExecutablePath(executable.data(), &size) != 0)
      return std::string();
  }
  char* resolved = realpath(executable.data(), nullptr);
  if (resolved) {
    std::string result(resolved);
    free(resolved);
    return result;
  }
  return std::string(executable.data());
}

void reexec_from_app_bundle(char** argv) {
  // NSBundle uses the invocation path, so a symlink outside the bundle
  // otherwise loses the app's identity and resources. Do this only for
  // standalone app executables, before initializing Cocoa or the VM.
  uint32_t size = 1024;
  std::vector<char> executable(size);
  if (_NSGetExecutablePath(executable.data(), &size) != 0) {
    executable.resize(size);
    if (_NSGetExecutablePath(executable.data(), &size) != 0)
      return;
  }
  char* resolved = realpath(executable.data(), nullptr);
  if (!resolved)
    return;

  std::string path(resolved);
  size_t contents = path.rfind(".app/Contents/MacOS/");
  bool bundled = contents != std::string::npos &&
      path.find('/', contents + strlen(".app/Contents/MacOS/")) == std::string::npos;
  if (bundled && strcmp(executable.data(), resolved) != 0) {
    argv[0] = resolved;
    execv(resolved, argv);
    perror("Unable to launch resolved app executable");
    exit(1);
  }
  free(resolved);
}

void factor_vm::c_to_factor_toplevel(cell quot) { c_to_factor(quot); }

// Darwin 9 is 10.5, Darwin 10 is 10.6
// http://en.wikipedia.org/wiki/Darwin_(operating_system)#Release_history
void early_init(void) {
  struct utsname u;
  int n;
  uname(&u);
  sscanf(u.release, "%d", &n);
  if (n < 9) {
    std::cout << "Factor requires macOS 10.5 or later.\n";
    exit(1);
  }
}

// You must free() this yourself.
const char* vm_executable_path(void) {
  return safe_strdup(resolve_executable_path().c_str());
}

const char* default_image_path(void) {
  std::string executable_path = resolve_executable_path();
  size_t last_slash = executable_path.rfind('/');
  std::string executable = last_slash == std::string::npos
                               ? executable_path
                               : executable_path.substr(last_slash + 1);
  std::string image = executable + ".image";

  static const char app_macos[] = ".app/Contents/MacOS/";
  size_t contents = executable_path.rfind(app_macos);
  if (contents != std::string::npos &&
      executable_path.find('/', contents + strlen(app_macos)) ==
          std::string::npos) {
    std::string bundle_path = executable_path.substr(0, contents + 4);
    std::string image_in_bundle = bundle_path + "/Contents/Resources/" + image;
    if (access(image_in_bundle.c_str(), F_OK) == 0)
      return safe_strdup(image_in_bundle.c_str());

    size_t bundle_slash = bundle_path.rfind('/');
    std::string root = bundle_slash == std::string::npos
                           ? std::string(".")
                           : bundle_path.substr(0, bundle_slash);
    return safe_strdup((root + "/" + image).c_str());
  }

  std::string dir = last_slash == std::string::npos
                        ? std::string(".")
                        : executable_path.substr(0, last_slash);
  return safe_strdup((dir + "/" + image).c_str());
}

void factor_vm::init_signals(void) {
  unix_init_signals();
  mach_initialize();
}

static mach_timebase_info_data_t init_mach_timebase() {
  mach_timebase_info_data_t info = {0, 0};
  kern_return_t ret = mach_timebase_info(&info);
  if (ret != 0 || info.denom == 0)
    fatal_error("mach_timebase_info failed", ret);
  return info;
}

uint64_t nano_count() {
  static const mach_timebase_info_data_t cached_timebase = init_mach_timebase();
  uint64_t time = mach_absolute_time();
  uint32_t numer = cached_timebase.numer;
  uint32_t denom = cached_timebase.denom;
  if (numer == denom)
    return time;
#ifdef __SIZEOF_INT128__
  // Apple Silicon uses numer=125, denom=3 (24 MHz). Multiply by the exact
  // reciprocal ceil(2^65 / 3) to avoid calling __udivti3 on every tick.
  if (denom == 3 && time <= UINT64_MAX / numer) {
    uint64_t scaled = time * numer;
    return (uint64_t)(((__uint128_t)scaled * 0xaaaaaaaaaaaaaaabULL) >> 65);
  }
  return (uint64_t)((__uint128_t)time * numer / denom);
#else
  return time / denom * numer +
         time % denom * numer / denom;
#endif
}

}
