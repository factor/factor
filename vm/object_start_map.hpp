namespace factor {

static const cell card_starts_inside_object = 0xff;

struct object_start_map {
  cell size, start;
  card* object_start_offsets;

  object_start_map(cell size, cell start, bool clear = true);
  ~object_start_map();
  object_start_map(const object_start_map&) = delete;
  object_start_map& operator=(const object_start_map&) = delete;

  cell find_object_containing_card(cell card_index);
  inline void record_object_start_offset(object* obj) {
    cell idx = addr_to_card((cell)obj - start);
    card obj_start = (card)((cell)obj & addr_card_mask);
    if (obj_start < object_start_offsets[idx])
      object_start_offsets[idx] = obj_start;
  }
  inline void set_object_start_offset(cell obj_addr) {
    object_start_offsets[addr_to_card(obj_addr - start)] =
        (card)(obj_addr & addr_card_mask);
  }
  void clear_object_start_offsets();
  void update_card_for_sweep(cell index, uint16_t mask);
  void update_range_for_sweep(mark_bits* state, cell start_idx, cell end_idx);
  void update_for_sweep(mark_bits* state, cell max_words = ~(cell)0);
  static void sweep_job(gc_par_job* j);
};

}
