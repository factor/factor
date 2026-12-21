#include "master.hpp"

namespace factor {

data_heap::data_heap(bump_allocator* vm_nursery,
                     cell young_size_,
                     cell aging_size_,
                     cell tenured_size_,
                     cell preferred_start,
                     bool lazy_tenured_starts) {

  if (young_size_ > ~(cell)0 - deck_size ||
      aging_size_ > ~(cell)0 - deck_size ||
      tenured_size_ > ~(cell)0 - deck_size)
    fatal_error("Out of memory in data_heap", tenured_size_);

  young_size_ = align(young_size_, deck_size);
  aging_size_ = align(aging_size_, deck_size);
  tenured_size_ = align(tenured_size_, deck_size);

  young_size = young_size_;
  aging_size = aging_size_;
  tenured_size = tenured_size_;

  if (aging_size > ~(cell)0 / 2 ||
      young_size > ~(cell)0 - 2 * aging_size ||
      tenured_size > ~(cell)0 - (young_size + 2 * aging_size) ||
      deck_size > ~(cell)0 - (young_size + 2 * aging_size + tenured_size))
    fatal_error("Out of memory in data_heap", tenured_size);

  cell total_size = young_size + 2 * aging_size + tenured_size + deck_size;
  seg = new segment(total_size, false, 0, preferred_start);

  cell cards_size = total_size / card_size;
  cards = (card*)calloc(cards_size, 1);
  if (!cards)
    fatal_error("Out of memory in data_heap cards", cards_size);
  cards_end = cards + cards_size;

  cell decks_size = total_size / deck_size;
  decks = (card_deck*)calloc(decks_size, 1);
  if (!decks)
    fatal_error("Out of memory in data_heap decks", decks_size);
  decks_end = decks + decks_size;

  start = align(seg->start, deck_size);

  tenured = new tenured_space(tenured_size, start, lazy_tenured_starts);

  aging = new aging_space(aging_size, tenured->end);
  aging_semispace = new aging_space(aging_size, aging->end);

  // Initialize vm nursery
  vm_nursery->here = aging_semispace->end;
  vm_nursery->start = aging_semispace->end;
  vm_nursery->end = vm_nursery->start + young_size;
  vm_nursery->size = young_size;
  nursery = vm_nursery;

  FACTOR_ASSERT(seg->end - nursery->end <= deck_size);
}

data_heap::~data_heap() {
  delete seg;
  delete aging;
  delete aging_semispace;
  delete tenured;
  free(cards);
  free(decks);
}

data_heap* data_heap::grow(bump_allocator* vm_nursery, cell requested_bytes) {
  FACTOR_ASSERT(vm_nursery->occupied_space() == 0);
  if (tenured_size > ~(cell)0 / 2)
    fatal_error("Out of memory growing data_heap", requested_bytes);
  cell base_size = 2 * tenured_size;
  cell extra = requested_bytes;
  if (extra > 0) {
    cell headroom = young_size + aging_size + data_alignment;
    if (extra > ~(cell)0 - headroom)
      fatal_error("Out of memory growing data_heap", requested_bytes);
    extra += headroom;
  }
  if (extra > ~(cell)0 - base_size)
    fatal_error("Out of memory growing data_heap", requested_bytes);
  cell new_tenured_size = base_size + extra;
  return new data_heap(vm_nursery, young_size, aging_size, new_tenured_size,
                       preferred_data_heap_base, true);
}

data_heap* data_heap::resize(bump_allocator* vm_nursery, cell new_tenured_size) {
  FACTOR_ASSERT(vm_nursery->occupied_space() == 0);
  return new data_heap(vm_nursery, young_size, aging_size, new_tenured_size,
                       preferred_data_heap_base, true);
}

template <typename Generation> void data_heap::clear_cards(Generation* gen) {
  cell first_card = addr_to_card(gen->start - start);
  cell last_card = addr_to_card(gen->end - start);
  memset(&cards[first_card], 0, last_card - first_card);
}

template <typename Generation> void data_heap::clear_decks(Generation* gen) {
  cell first_deck = addr_to_deck(gen->start - start);
  cell last_deck = addr_to_deck(gen->end - start);
  memset(&decks[first_deck], 0, last_deck - first_deck);
}

void data_heap::reset_nursery() {
  nursery->flush();
}

void data_heap::reset_aging() {
  aging->flush();
  clear_cards(aging);
  clear_decks(aging);
  aging->starts.clear_object_start_offsets();
}

void data_heap::reset_tenured() {
  cell first_deck = addr_to_deck(tenured->start - start);
  cell last_deck = addr_to_deck(tenured->end - start);
  cell di = first_deck;
  while (di + 8 <= last_deck) {
    uint64_t w;
    memcpy(&w, &decks[di], sizeof(w));
    if (w == 0) {
      di += 8;
      continue;
    }
    for (cell j = 0; j < 8; j++) {
      if (decks[di + j] != 0) {
        decks[di + j] = 0;
        memset(&cards[(di + j) * cards_per_deck], 0, cards_per_deck);
      }
    }
    di += 8;
  }
  for (; di < last_deck; di++) {
    if (decks[di] != 0) {
      decks[di] = 0;
      memset(&cards[di * cards_per_deck], 0, cards_per_deck);
    }
  }
}

bool data_heap::high_fragmentation_p() {
  return !tenured->has_block_greater_than(high_water_mark());
}

bool data_heap::low_memory_p() {
  return tenured->free_space <= high_water_mark() ||
         tenured->free_space < tenured->size / 4;
}

void factor_vm::set_data_heap(data_heap* data_) {
  data = data_;
  cards_offset = (cell)data->cards - addr_to_card(data->start);
  decks_offset = (cell)data->decks - addr_to_deck(data->start);
}

data_heap_room factor_vm::data_room() {
  data_heap_room room;

  room.nursery_size = data->nursery->size;
  room.nursery_occupied = data->nursery->occupied_space();
  room.nursery_free = data->nursery->free_space();
  room.aging_size = data->aging->size;
  room.aging_occupied = data->aging->occupied_space();
  room.aging_free = data->aging->free_space();
  room.tenured_size = data->tenured->size;
  room.tenured_occupied = data->tenured->occupied_space();
  room.tenured_total_free = data->tenured->free_space;
  room.tenured_contiguous_free = data->tenured->largest_free_block();
  room.tenured_free_block_count = data->tenured->free_block_count;
  room.cards = data->cards_end - data->cards;
  room.decks = data->decks_end - data->decks;
  room.mark_stack = mark_stack.capacity() * sizeof(cell);

  return room;
}

// Allocates memory
void factor_vm::primitive_data_room() {
  data_heap_room room = data_room();
  ctx->push(tag<byte_array>(byte_array_from_value(&room)));
}

// Allocates memory
object* factor_vm::allot_large_object(cell type, cell size, bool mark_cards) {
  cell aligned_size = align(size, data_alignment);
  cell headroom = data->high_water_mark() + data_alignment;
  if (aligned_size < size || aligned_size > ~(cell)0 - headroom)
    fatal_error("Out of memory in allot_large_object", size);

  // Ensure tenured keeps strictly more than high_water_mark() contiguous bytes
  // after this allocation so !data->high_fragmentation_p() holds on next GC.
  cell required_free = aligned_size + headroom;
  if (!data->tenured->can_allot_p(required_free)) {
    if (required_free <= data->tenured->size)
      gc(COLLECT_COMPACT_OP, aligned_size);

    // If it still won't fit, drain nursery (required by data_heap::grow) and grow.
    if (!data->tenured->can_allot_p(required_free)) {
      if (data->nursery->occupied_space() > 0)
        primitive_minor_gc();
      if (!data->tenured->can_allot_p(required_free))
        gc(COLLECT_GROWING_DATA_HEAP_OP, aligned_size);
    }
  }
  object* obj = data->tenured->allot(aligned_size);
  if (!obj)
    fatal_error("Out of memory in allot_large_object", size);

  // Allows initialization code to store old->new pointers
  // without hitting the write barrier in the common case of
  // a nursery allocation. Pointer-free objects (byte_array, bignum)
  // never contain GC slots; strings only have GC slots in their header.
  if (mark_cards) {
    if (type == STRING_TYPE)
      write_barrier(obj, sizeof(string));
    else if (type != BYTE_ARRAY_TYPE && type != BIGNUM_TYPE)
      write_barrier(obj, aligned_size);
  }

  obj->initialize(type);
  return obj;
}

// Allocates memory
object* factor_vm::allot_object_slow(cell type, cell size, bool mark_cards) {
  cell aligned_size = align(size, data_alignment);

  // If the object is bigger than or equal to the nursery, allocate in tenured.
  if (aligned_size < size || size >= nursery.size)
    return allot_large_object(type, size, mark_cards);

  // Allocate in the nursery after a minor GC.
  if (nursery.here + aligned_size > nursery.end)
    primitive_minor_gc();

  object* obj = nursery.allot(aligned_size);
  obj->initialize(type);

  return obj;
}

// Allocates memory
cell factor_vm::instances(cell type) {
  primitive_full_gc();

  std::vector<cell> objects;
  if (type == TYPE_COUNT)
    objects.reserve(data->tenured->occupied_space() / 64);
  auto object_accumulator = [&](object* obj) {
    cell t = obj->type();
    if (type == TYPE_COUNT || t == type)
      objects.push_back(RETAG(obj, t));
  };
  each_object(object_accumulator);
  return std_vector_to_array(objects);
}

// Allocates memory
void factor_vm::primitive_all_instances() {
  ctx->push(instances(TYPE_COUNT));
}

}
