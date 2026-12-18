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
  void record_object_start_offset(object* obj);
  void clear_object_start_offsets();
  void update_card_for_sweep(cell index, uint16_t mask);
  void update_range_for_sweep(mark_bits* state, cell start_idx, cell end_idx);
  void update_for_sweep(mark_bits* state);
  static void sweep_job(gc_par_job* j);
};

}
