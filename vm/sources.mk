VERSION = 0.103

VM_COMMON_OBJS = \
	$(VM_OBJ_PREFIX)aging_collector$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)alien$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)arrays$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)bignum$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)byte_arrays$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)callbacks$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)callstack$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)code_blocks$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)code_heap$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)compaction$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)contexts$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)data_heap$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)data_heap_checker$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)debug$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)dispatch$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)entry_points$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)errors$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)factor$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)full_collector$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)gc$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)image$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)inline_cache$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)instruction_operands$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)io$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)jit$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)math$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)mvm$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)nursery_collector$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)object_start_map$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)objects$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)primitives$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)quotations$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)run$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)safepoints$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)sampling_profiler$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)strings$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)to_tenured_collector$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)tuples$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)utilities$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)vm$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)words$(VM_OBJ_SUFFIX) \
	$(VM_OBJ_PREFIX)zstd$(VM_OBJ_SUFFIX)
