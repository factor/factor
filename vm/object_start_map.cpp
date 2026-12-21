#include "master.hpp"

namespace factor {

object_start_map::object_start_map(cell size, cell start, bool clear)
    : size(size), start(start) {
  cell card_count = size / card_size;
  object_start_offsets = new card[card_count];
  if (clear)
    clear_object_start_offsets();
}

object_start_map::~object_start_map() { delete[] object_start_offsets; }

cell object_start_map::find_object_containing_card(cell card_index) {
  if (object_start_offsets[card_index] == 0)
    return start + card_index * card_size;
  while (card_index >= 8) {
    uint64_t w;
    memcpy(&w, &object_start_offsets[card_index - 8], sizeof(w));
    if (w != ~0ULL)
      break;
    card_index -= 8;
  }
  while (card_index > 0) {
    card_index--;
    card offset = object_start_offsets[card_index];
    if (offset != card_starts_inside_object)
      return start + card_index * card_size + offset;
  }
  return start;
}

// we need to remember the first object allocated in the card
void object_start_map::record_object_start_offset(object* obj) {
  cell idx = addr_to_card((cell)obj - start);
  card obj_start = ((cell)obj & addr_card_mask);
  object_start_offsets[idx] = std::min(object_start_offsets[idx], obj_start);
}

void object_start_map::clear_object_start_offsets() {
  memset(object_start_offsets, card_starts_inside_object, addr_to_card(size));
}

void object_start_map::update_card_for_sweep(cell index, uint16_t mask) {
  cell offset = object_start_offsets[index];
  if (offset != card_starts_inside_object) {
    mask >>= (offset / data_alignment);

    if (mask == 0) {
      // The rest of the block after the old object start is free
      object_start_offsets[index] = card_starts_inside_object;
    } else if ((mask & 1) == 0) {
      // Move the object start forward if necessary
      object_start_offsets[index] =
          (card)(offset + (rightmost_set_bit(mask) * data_alignment));
    }
  }
}

void object_start_map::update_range_for_sweep(mark_bits* state,
                                              cell start_idx, cell end_idx) {
  for (cell index = start_idx; index < end_idx; index++) {
    cell mask = state->marked[index];
    if (mask == ~(cell)0)
      continue;
#ifdef FACTOR_64
    if (mask == 0) {
      uint32_t all_free = 0xffffffffu;
      uint32_t current;
      memcpy(&current, &object_start_offsets[index * 4], sizeof(current));
      if (current != all_free)
        memcpy(&object_start_offsets[index * 4], &all_free, sizeof(all_free));
      continue;
    }
    update_card_for_sweep(index * 4, mask & 0xffff);
    update_card_for_sweep(index * 4 + 1, (mask >> 16) & 0xffff);
    update_card_for_sweep(index * 4 + 2, (mask >> 32) & 0xffff);
    update_card_for_sweep(index * 4 + 3, (mask >> 48) & 0xffff);
#else
    if (mask == 0) {
      uint16_t all_free = 0xffffu;
      uint16_t current;
      memcpy(&current, &object_start_offsets[index * 2], sizeof(current));
      if (current != all_free)
        memcpy(&object_start_offsets[index * 2], &all_free, sizeof(all_free));
      continue;
    }
    update_card_for_sweep(index * 2, mask & 0xffff);
    update_card_for_sweep(index * 2 + 1, (mask >> 16) & 0xffff);
#endif
  }
}

void object_start_map::sweep_job(gc_par_job* j) {
  static_cast<object_start_map*>(j->a)->update_range_for_sweep(
      static_cast<mark_bits*>(j->b), j->start, j->end);
}

void object_start_map::update_for_sweep(mark_bits* state, cell max_words) {
  cell limit = max_words < state->bits_size ? max_words : state->bits_size;
  if (limit >= gc_par_min_words) {
    gc_worker_pool& pool = gc_worker_pool::instance();
    if (auto guard = pool.try_acquire()) {
      cell chunk = limit / gc_par_threads;
      for (int t = 0; t < gc_par_threads; t++) {
        cell st = (cell)t * chunk;
        cell en = (t == gc_par_threads - 1) ? limit : st + chunk;
        pool.jobs[t] = {this, state, st, en, 0};
      }
      pool.dispatch(sweep_job);
      sweep_job(&pool.jobs[0]);
      pool.wait();
      return;
    }
  }
  update_range_for_sweep(state, 0, limit);
}

}
