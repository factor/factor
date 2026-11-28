#include "master.hpp"

namespace factor {

void factor_vm::primitive_exit() { exit((int)to_fixnum(ctx->pop())); }

void exit(int status) {
  close_console();
  ::exit(status);
}

#if defined(__GNUC__) || defined(__clang__)
__attribute__((noinline, cold))
#endif
static void report_monotonic_counter_decreased(uint64_t last, uint64_t nanos) {
  std::cout << "Monotonic counter decreased from 0x";
  std::cout << std::hex << last;
  std::cout << " to 0x" << nanos << "." << std::dec << "\n";
  std::cout << "Please report this error.\n";
  current_vm()->factorbug();
}

void factor_vm::primitive_nano_count() {
  uint64_t nanos = nano_count();
  if (__builtin_expect(nanos < last_nano_count, 0))
    report_monotonic_counter_decreased(last_nano_count, nanos);
  last_nano_count = nanos;
  if (__builtin_expect(nanos <= (uint64_t)fixnum_max, 1))
    ctx->push(tag_fixnum((fixnum)nanos));
  else
    ctx->push(from_unsigned_8(nanos));
}

void factor_vm::primitive_sleep() { sleep_nanos(to_unsigned_8(ctx->pop())); }

}
