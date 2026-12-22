#include "master.hpp"

namespace factor {

void factor_vm::collect_to_tenured() {
  // Copy live objects from aging space to tenured space.
  mark_stack.clear();
  slot_visitor<from_tenured_refs_copier>
      visitor(this, from_tenured_refs_copier(data->tenured, &mark_stack));

  gc_event* event = current_gc->event;

  {
    gc_phase_scope scope(event, event ? &event->root_scan_time : NULL);
    visitor.visit_all_roots();
    scope.finish();
  }

  {
    gc_phase_scope scope(event, event ? &event->times[PHASE_CARD_SCAN] : NULL);
    visitor.visit_cards(data->tenured, card_points_to_aging, 0xff);
    scope.finish();
    if (event) {
      event->cards_scanned += visitor.cards_scanned;
      event->decks_scanned += visitor.decks_scanned;
    }
  }

  {
    gc_phase_scope scope(event, event ? &event->times[PHASE_CODE_SCAN] : NULL);
    visitor.visit_code_heap_roots(&code->points_to_aging);
    scope.finish();
    if (event) {
      event->code_blocks_scanned += code->points_to_aging.size();
    }
  }
  {
    gc_phase_scope scope(event, event ? &event->cheney_copy_time : NULL);
    visitor.visit_mark_stack(&mark_stack);
    scope.finish();
  }

  data->reset_nursery();
  data->reset_aging();
  code->clear_remembered_set();
}

}
