namespace factor {

struct from_tenured_refs_copier : no_fixup {
  tenured_space* tenured;
  std::vector<cell> *mark_stack;
  const cell tenured_start;
  const cell tenured_size;

  from_tenured_refs_copier(tenured_space* tenured,
                           std::vector<cell> *mark_stack)
      : tenured(tenured),
        mark_stack(mark_stack),
        tenured_start(tenured->start),
        tenured_size(tenured->size) {}

  FACTOR_NOINLINE object* copy_object(object* obj) {
    cell hdr = obj->header;
    if (hdr & 2) {
      do {
        obj = (object*)UNTAG(hdr);
        hdr = obj->header;
      } while (hdr & 2);

      if (((cell)obj - tenured_start) < tenured_size)
        return obj;
    }

    cell obj_type = (hdr >> 2) & TAG_MASK;
    cell size = object_size_no_fixup(obj, obj_type);
    object* newpointer = tenured->allot_aligned(size);
    if (FACTOR_UNLIKELY(!newpointer))
      throw must_start_gc_again();

    copy_aligned_object(newpointer, obj, size);
    obj->forward_to(newpointer);

    bool is_leaf = (obj_type == FLOAT_TYPE || obj_type == BIGNUM_TYPE ||
                    obj_type == BYTE_ARRAY_TYPE ||
                    (obj_type == STRING_TYPE &&
                     newpointer->slots()[2] == false_object &&
                     immediate_p(newpointer->slots()[3])));
    if (!is_leaf)
      mark_stack->push_back((cell)newpointer);
    return newpointer;
  }

  FACTOR_ALWAYS_INLINE object* fixup_data(object* obj) {
    if (FACTOR_LIKELY(((cell)obj - tenured_start) < tenured_size))
      return obj;

    return copy_object(obj);
  }
};

}
