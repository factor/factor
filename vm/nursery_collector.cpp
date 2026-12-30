#include "master.hpp"

namespace factor {

struct nursery_copier : no_fixup {
  const cell nursery_start;
  const cell nursery_size;
  aging_space* aging;

  nursery_copier(bump_allocator* nursery, aging_space* aging)
      : nursery_start(nursery->start),
        nursery_size(nursery->size),
        aging(aging) {}

  FACTOR_NOINLINE object* copy_object(object* obj, cell hdr) {
    cell size = object_size_no_fixup(obj, (hdr >> 2) & TAG_MASK);
    object* newpointer = aging->allot_aligned(size);
    if (FACTOR_UNLIKELY(!newpointer))
      throw must_start_gc_again();

    copy_aligned_object(newpointer, obj, size);
    obj->forward_to(newpointer);
    return newpointer;
  }

  FACTOR_ALWAYS_INLINE object* fixup_data(object* obj) {
    if (FACTOR_LIKELY(((cell)obj - nursery_start) >= nursery_size))
      return obj;

    cell hdr = obj->header;
    if (hdr & 2)
      return (object*)UNTAG(hdr);

    return copy_object(obj, hdr);
  }
};

void factor_vm::collect_nursery() {
  // Copy live objects from the nursery (as determined by the root set and
  // marked cards in aging and tenured) to aging space.
  slot_visitor<nursery_copier>
      visitor(this, nursery_copier(data->nursery, data->aging));

  cell scan = data->aging->start + data->aging->occupied_space();
  gc_event* event = current_gc->event;

  {
    gc_phase_scope scope(event, event ? &event->root_scan_time : NULL);
    visitor.visit_all_roots();
    scope.finish();
  }

  {
    gc_phase_scope scope(event, event ? &event->times[PHASE_CARD_SCAN] : NULL);
    visitor.template visit_cards<true>(data->tenured, card_points_to_nursery,
                                       card_points_to_nursery,
                                       data->aging->start, data->aging->end);
    visitor.visit_cards(data->aging, card_points_to_nursery, 0xff);
    scope.finish();
    if (event) {
      event->cards_scanned += visitor.cards_scanned;
      event->decks_scanned += visitor.decks_scanned;
    }
  }

  {
    gc_phase_scope scope(event, event ? &event->times[PHASE_CODE_SCAN] : NULL);
    visitor.visit_code_heap_roots(&code->points_to_nursery);
    scope.finish();
    if (event) {
      event->code_blocks_scanned += code->points_to_nursery.size();
    }
  }

  {
    gc_phase_scope scope(event, event ? &event->cheney_copy_time : NULL);
    visitor.cheneys_algorithm(data->aging, scan);
    scope.finish();
  }

  data->reset_nursery();
  code->clear_points_to_nursery();
}

}
