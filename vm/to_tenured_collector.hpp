namespace factor {

struct from_tenured_refs_copier : no_fixup {
  tenured_space* tenured;
  std::vector<cell> *mark_stack;

  from_tenured_refs_copier(tenured_space* tenured,
                           std::vector<cell> *mark_stack)
      : tenured(tenured), mark_stack(mark_stack) { }

  inline object* fixup_data(object* obj) {
    if (tenured->contains_p(obj)) {
      return obj;
    }

    // Is there another forwarding pointer?
    if (obj->forwarding_pointer_p()) {
      do {
        obj = obj->forwarding_pointer();
      } while (obj->forwarding_pointer_p());

      if (tenured->contains_p(obj)) {
        return obj;
      }
    }

    cell size = obj->size();
    object* newpointer = tenured->allot(size);
    if (!newpointer)
      throw must_start_gc_again();

    memcpy(newpointer, obj, size);
    obj->forward_to(newpointer);

    if (!newpointer->leaf_p())
      mark_stack->push_back((cell)newpointer);
    return newpointer;
  }
};

}
