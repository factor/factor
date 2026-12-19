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

  inline object* fixup_data(object* obj) {
    if (((cell)obj - tenured_start) < tenured_size) {
      return obj;
    }

    // Is there another forwarding pointer?
    if (obj->forwarding_pointer_p()) {
      do {
        obj = obj->forwarding_pointer();
      } while (obj->forwarding_pointer_p());

      if (((cell)obj - tenured_start) < tenured_size) {
        return obj;
      }
    }

    cell size = obj->size();
    object* newpointer = tenured->allot(size);
    if (!newpointer)
      throw must_start_gc_again();

    copy_aligned_object(newpointer, obj, size);
    obj->forward_to(newpointer);

    if (!newpointer->leaf_p())
      mark_stack->push_back((cell)newpointer);
    return newpointer;
  }
};

}
