#include "master.hpp"

namespace factor {

object_start_map::object_start_map(cell size, cell start, bool clear)
    : size(size), start(start) {
  cell card_count = size / card_size;
  object_start_offsets = new card[card_count];
  object_start_offsets_end = object_start_offsets + card_count;
  if (clear)
    clear_object_start_offsets();
}

object_start_map::~object_start_map() { delete[] object_start_offsets; }

cell object_start_map::find_object_containing_card(cell card_index) {
  if (object_start_offsets[card_index] == 0)
    return start + card_index * card_size;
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

void object_start_map::update_for_sweep(mark_bits* state) {
  for (cell index = 0; index < state->bits_size; index++) {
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

}
