#include "master.hpp"

namespace factor {

void factor_vm::enqueue_fep() {
  if (fep_p)
    fatal_error("Low-level debugger interrupted", 0);
  atomic::store(&safepoint_fep_p, true);
  code->set_safepoint_guard(true);
}

void factor_vm::enqueue_samples(cell sample_count,
                                cell pc,
                                bool foreign_thread_p) {

  if (!atomic::load(&sampling_profiler_p))
    return;
  atomic::fetch_add(&current_sample.sample_count, sample_count);

  if (foreign_thread_p)
    atomic::fetch_add(&current_sample.foreign_thread_sample_count, sample_count);
  else {
    if (atomic::load(&current_gc_p))
      atomic::fetch_add(&current_sample.gc_sample_count, sample_count);
    if (atomic::load(&current_jit_count) > 0)
      atomic::fetch_add(&current_sample.jit_sample_count, sample_count);
    if (!code->seg->in_segment_p(pc))
      atomic::fetch_add(&current_sample.foreign_sample_count, sample_count);
  }
  code->set_safepoint_guard(true);
}

// A debugger interrupt that arrived while the sample was recorded also
// armed the page; keep it. Check after disarming so the interrupt cannot
// be lost.
void factor_vm::disarm_safepoint_after_sample() {
  code->set_safepoint_guard(false);

  if (atomic::load(&safepoint_fep_p))
    code->set_safepoint_guard(true);
}

// Allocates memory (record_sample)
void factor_vm::handle_safepoint(cell pc) {
  faulting_p = 0;

  if (atomic::load(&safepoint_fep_p)) {
    code->set_safepoint_guard(false);
    // Clear before entering factorbug() so non-local unwinds (e.g. the "t"
    // command throwing ERROR_INTERRUPT) do not leave safepoint_fep_p stuck.
    atomic::store(&safepoint_fep_p, false);
    if (atomic::load(&sampling_profiler_p))
      end_sampling_profiler();
    std::cout << "Interrupted\n";
    if (atomic::load(&stop_on_ctrl_break)) {
      /* Ctrl-Break throws an exception, interrupting the main thread, same
         as the "t" command in the factorbug debugger. But for Ctrl-Break to
         work we don't require the debugger to be activated, or even enabled. */
      general_error(ERROR_INTERRUPT, false_object, false_object);
      FACTOR_ASSERT(false);
    }
    factorbug();
  } else if (atomic::load(&sampling_profiler_p)) {
    FACTOR_ASSERT(code->seg->in_segment_p(pc));
    code_block* block = code->code_block_for_address(pc);
    bool prolog_p = block->entry_point() == pc;

    record_sample(prolog_p);

    // Disarm once after recording; if a timer tick re-armed during
    // record_sample, this avoids immediately sampling again at the same
    // safepoint, while preserving any debugger interrupt that arrived.
    disarm_safepoint_after_sample();
  } else {
    code->set_safepoint_guard(false);
  }
}

}
