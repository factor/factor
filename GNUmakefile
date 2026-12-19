# build-<target> or build
BUILD_DIR ?= build

ifdef CONFIG
	VM_OBJ_PREFIX := $(BUILD_DIR)/
	VM_OBJ_SUFFIX := .o
	include vm/sources.mk

	GIT_DESCRIBE := $(shell git describe --all 2>/dev/null || echo unknown)
	GIT_REV := $(shell git rev-parse HEAD 2>/dev/null || echo unknown)
	GIT_LABEL := $(GIT_DESCRIBE)-$(GIT_REV)
	BUNDLE := Factor.app
	DEBUG ?= 0
	REPRODUCIBLE ?= 0
	LTO ?= 0

	ifeq ($(origin CC),default)
		CC :=
	endif
	ifeq ($(origin CXX),default)
		CXX :=
	endif

	XCODE_PATH ?= /Applications/Xcode.app
	MACOS_32_SDK ?= MacOSX10.11.sdk

	ARCHITECTURE_FLAG :=
	EXE_LDFLAGS :=
	STRIP_LDFLAGS :=

	include $(CONFIG)

	ifeq ($(CC),)
		CC := $(shell which clang cc 2>/dev/null | head -n 1)
	endif

	# gmake's default CXX is g++, we prefer c++
	ifeq ($(CXX),)
		CXX := $(shell which clang++ c++ 2>/dev/null | head -n 1)
	endif

	IS_CLANG := $(shell $(TOOLCHAIN_PREFIX)$(CC) -dM -E - < /dev/null 2>/dev/null | grep -q '__clang__' && echo 1 || echo 0)

	# clang spams warnings if we use -Wl,--no-as-needed with -c; keep it on link lines only.
	ifdef LINUX_BUILD
		ifeq ($(IS_CLANG),0)
			LDFLAGS += -Wl,--no-as-needed
		endif
	endif

	# Aligned FFI fixtures use the current ABI for both callers and callees.
	# Suppress GCC's historical i386 ABI transition notes for this library.
	ifeq ($(IS_CLANG),0)
		ifneq ($(filter -m32,$(ARCHITECTURE_FLAG)),)
			FFI_TEST_CFLAGS += -Wno-psabi
		endif
	endif

	ifneq ($(LTO), 0)
		ifeq ($(filter -flto%,$(CC_OPT)),)
			ifeq ($(IS_CLANG), 1)
				CC_OPT += -flto=thin
			else
				CC_OPT += -flto=auto
			endif
		endif
		ifeq ($(filter -flto%,$(CXX_OPT)),)
			ifeq ($(IS_CLANG), 1)
				CXX_OPT += -flto=thin
			else
				CXX_OPT += -flto=auto
			endif
		endif
	endif

	COMMON_FLAGS := -Wall \
		-Wextra \
		-pedantic \
		-DFACTOR_VERSION="$(VERSION)" \
		-DFACTOR_GIT_LABEL="$(GIT_LABEL)"

	SITE_CFLAGS += $(SITE_COMMON_FLAGS)
	SITE_CXXFLAGS += $(SITE_COMMON_FLAGS)
	ASFLAGS += $(COMMON_FLAGS) $(ARCHITECTURE_FLAG)
	CFLAGS += $(SITE_CFLAGS) $(COMMON_FLAGS) $(ARCHITECTURE_FLAG)
	# Use C++17 standard
	CXX_STD := c++17
	CXXFLAGS += -std=$(CXX_STD) -fno-rtti $(SITE_CXXFLAGS) $(COMMON_FLAGS) $(ARCHITECTURE_FLAG)
	LINKER_FLAGS += $(SITE_COMMON_LINKER_FLAGS) $(CC_OPT)

	# WARNINGS=1 ./build.sh compile - enable all reasonable warnings
	ifdef WARNINGS
		ifneq ($(WARNINGS), 0)
			WARNING_FLAGS := -Wcast-align -Wcast-qual -Wwrite-strings \
				-Wconversion -Wsign-conversion -Wformat=2 -Wformat-security \
				-Wnull-dereference -Wstack-protector -Wtrampolines -Walloca \
				-Wvla -Warray-bounds=2 -Wimplicit-fallthrough=3 \
				-Wshift-overflow=2 -Wstringop-overflow=4 -Wlogical-op \
				-Wduplicated-cond -Wduplicated-branches -Wformat-signedness \
				-Wshadow -Wstrict-overflow=4 -Wundef -Wstrict-prototypes \
				-Wswitch-default -Wswitch-enum -Wstack-usage=8192 \
				-Wcast-function-type -Wdouble-promotion

			# C++ specific warnings
			CXX_WARNING_FLAGS := -Woverloaded-virtual -Wsign-promo \
				-Wstrict-null-sentinel -Wnoexcept -Wold-style-cast \
				-Wzero-as-null-pointer-constant -Wextra-semi -Wuseless-cast

			ifeq ($(IS_CLANG), 1)
				# For Clang, use -Weverything and disable specific warnings that are too noisy
				WARNING_FLAGS := -Weverything -Wno-c++98-compat -Wno-c++98-compat-pedantic \
					-Wno-padded -Wno-global-constructors -Wno-exit-time-destructors \
					-Wno-weak-vtables -Wno-poison-system-directories \
					-Wno-missing-prototypes -Wno-reserved-macro-identifier \
					-Wno-reserved-identifier -Wno-documentation -Wno-documentation-unknown-command \
					-Wno-float-equal -Wno-unused-macros -Wno-switch-enum \
					-Wno-covered-switch-default -Wno-cast-qual -Wno-unused-parameter \
					-Wno-disabled-macro-expansion -Wno-c++20-compat \
					-Wno-sign-conversion -Wno-implicit-int-float-conversion \
					-Wno-double-promotion -Wno-shadow-field-in-constructor \
					-Wno-implicit-float-conversion -Wno-shorten-64-to-32 \
					-Wno-old-style-cast -Wno-zero-as-null-pointer-constant \
					-Wno-suggest-override -Wno-suggest-destructor-override \
					-Wno-c++17-compat-mangling -Wno-comma -Wno-conditional-uninitialized \
					-Wno-unsafe-buffer-usage -Wno-date-time
				CXX_WARNING_FLAGS :=
			endif

			CFLAGS += $(WARNING_FLAGS)
			CXXFLAGS += $(WARNING_FLAGS) $(CXX_WARNING_FLAGS)
		endif
	endif

	# SANITIZER=address ./build.sh compile
	# address,thread,undefined,leak
	ifdef SANITIZER
		CFLAGS += -fsanitize=$(SANITIZER)
		CXXFLAGS += -fsanitize=$(SANITIZER)
		LDFLAGS += -fsanitize=$(SANITIZER)
	endif

	PCH_TARGET :=
	PCHFLAGS :=

	ifneq ($(DEBUG), 0)
		CFLAGS += -g -DFACTOR_DEBUG
		CXXFLAGS += -g -DFACTOR_DEBUG
	else
		OPTIMIZATION := -O3
		CFLAGS += $(CC_OPT) $(OPTIMIZATION)
		CXXFLAGS += $(CXX_OPT) $(OPTIMIZATION)
		LDFLAGS += $(STRIP_LDFLAGS)
		ifeq ($(IS_CLANG), 1)
			PCH_TARGET := $(BUILD_DIR)/master.hpp.gch
			PCHFLAGS := -Winvalid-pch -include-pch $(PCH_TARGET)
		endif
	endif

	ifneq ($(REPRODUCIBLE), 0)
		CFLAGS += -DFACTOR_REPRODUCIBLE
		CXXFLAGS += -DFACTOR_REPRODUCIBLE
	endif

	ENGINE := $(DLL_PREFIX)factor$(DLL_SUFFIX)$(DLL_EXTENSION)
	EXECUTABLE := factor$(EXE_SUFFIX)$(EXE_EXTENSION)
	CONSOLE_EXECUTABLE := factor$(EXE_SUFFIX)$(CONSOLE_EXTENSION)

	DLL_OBJS := $(PLAF_DLL_OBJS) $(VM_COMMON_OBJS)
	EXE_OBJS := $(PLAF_EXE_OBJS)

	FFI_TEST_LIBRARY := libfactor-ffi-test$(SHARED_DLL_EXTENSION)
	TEST_OBJS := $(BUILD_DIR)/ffi_test.o

	DEPFLAGS = -MMD -MP -MF $(BUILD_DIR)/$*.d -MT $@
	DEPS := $(wildcard $(BUILD_DIR)/*.d)
endif

# if CONFIG is not set, call build.sh and find a CONFIG
# build.sh will call GNUmakefile again to start the build
default:
	$(MAKE) $(shell ./build.sh make-target)

ifndef CONFIG
test-vm:
	$(MAKE) test-vm CONFIG=vm/Config.$(subst -,.,$(shell ./build.sh make-target))
endif

help:
	@echo "Run '$(MAKE)' with one of the following parameters:"
	@echo ""
	@echo "linux-x86-32"
	@echo "linux-x86-64"
	@echo "linux-ppc-32"
	@echo "linux-ppc-64"
	@echo "linux-arm-32"
	@echo "linux-arm-64"
	@echo "linux-riscv-32"
	@echo "linux-riscv-64"
	@echo "freebsd-x86-32"
	@echo "freebsd-x86-64"
	@echo "freebsd-arm-64"
	@echo "macos-x86-32"
	@echo "macos-x86-64"
	@echo "macos-x86-fat"
	@echo "macos-arm-64"
	@echo "windows-x86-32"
	@echo "windows-x86-64"
	@echo "windows-arm-64"
	@echo ""
	@echo "Additional modifiers:"
	@echo ""
	@echo "DEBUG=1  compile VM with debugging information"
	@echo "REPRODUCIBLE=1  compile VM without timestamp"
	@echo "WARNINGS=1  compile VM with comprehensive warning flags"
	@echo "SANITIZER=...  compile VM with sanitizer (address,thread,undefined,leak)"
	@echo "SITE_CFLAGS=...  additional C optimization flags"
	@echo "SITE_CXXFLAGS=...  additional C++ optimization flags"
	@echo "LTO=1  compile VM with Link Time Optimization"
	@echo "X11=1  force link with X11 libraries instead of Cocoa (only on macOS)"

ALL = factor-executable factor-ffi-test factor-lib
ALL_MACOS = macos.app factor-ffi-test factor-lib

freebsd-x86-32:
	$(MAKE) $(ALL) CONFIG=vm/Config.freebsd.x86.32

freebsd-x86-64:
	$(MAKE) $(ALL) CONFIG=vm/Config.freebsd.x86.64

freebsd-arm-64:
	$(MAKE) $(ALL) CONFIG=vm/Config.freebsd.arm.64

macos-x86-32:
	$(MAKE) $(ALL_MACOS) CONFIG=vm/Config.macos.x86.32

macos-x86-64:
	$(MAKE) $(ALL_MACOS) CONFIG=vm/Config.macos.x86.64

macos-x86-fat:
	$(MAKE) $(ALL_MACOS) CONFIG=vm/Config.macos.x86.fat

macos-arm-64:
	$(MAKE) $(ALL_MACOS) CONFIG=vm/Config.macos.arm.64

linux-arm-32:
	$(MAKE) $(ALL) CONFIG=vm/Config.linux.arm.32

linux-arm-64:
	$(MAKE) $(ALL) CONFIG=vm/Config.linux.arm.64

linux-riscv-32:
	$(MAKE) $(ALL) CONFIG=vm/Config.linux.riscv.32

linux-riscv-64:
	$(MAKE) $(ALL) CONFIG=vm/Config.linux.riscv.64

linux-x86-32:
	$(MAKE) $(ALL) CONFIG=vm/Config.linux.x86.32

linux-x86-64:
	$(MAKE) $(ALL) CONFIG=vm/Config.linux.x86.64

linux-ppc-32:
	$(MAKE) $(ALL) CONFIG=vm/Config.linux.ppc.32

linux-ppc-64:
	$(MAKE) $(ALL) CONFIG=vm/Config.linux.ppc.64

windows-x86-32:
	$(MAKE) $(ALL) factor-console CONFIG=vm/Config.windows.x86.32

windows-x86-64:
	$(MAKE) $(ALL) factor-console CONFIG=vm/Config.windows.x86.64

windows-arm-64:
	$(MAKE) $(ALL) factor-console CONFIG=vm/Config.windows.arm.64

# Actually build Factor
ifdef CONFIG

$(BUILD_DIR):
	@echo BUILD_DIR: $(BUILD_DIR)
	@mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/master.hpp.gch: vm/master.hpp | $(BUILD_DIR)
	$(TOOLCHAIN_PREFIX)$(CXX) -c -x c++-header $(CXXFLAGS) -MMD -MP -MF $(BUILD_DIR)/master.hpp.d -MT $@ -o $@ $<

$(BUILD_DIR)/%.o: vm/%.cpp $(PCH_TARGET) | $(BUILD_DIR)
	$(TOOLCHAIN_PREFIX)$(CXX) -c $(CXXFLAGS) $(PCHFLAGS) $(DEPFLAGS) -o $@ $<

$(BUILD_DIR)/%.o: vm/%.mm | $(BUILD_DIR)
	$(TOOLCHAIN_PREFIX)$(CXX) -c $(CXXFLAGS) $(DEPFLAGS) -o $@ $<

$(BUILD_DIR)/%.o: vm/%.S | $(BUILD_DIR)
	$(TOOLCHAIN_PREFIX)$(CC) -c $(ASFLAGS) -o $@ $<

$(FFI_TEST_LIBRARY): $(TEST_OBJS) | $(BUILD_DIR)
	$(TOOLCHAIN_PREFIX)$(CC) $(CFLAGS) $(FFI_TEST_CFLAGS) $(SHARED_FLAG) -o $@ $(TEST_OBJS)

$(BUILD_DIR)/resources.o: vm/factor.rs | $(BUILD_DIR)
	$(TOOLCHAIN_PREFIX)$(WINDRES) --preprocessor=cat $< $@

$(BUILD_DIR)/ffi_test.o: vm/ffi_test.c | $(BUILD_DIR)
	$(TOOLCHAIN_PREFIX)$(CC) -c $(CFLAGS) $(FFI_TEST_CFLAGS) -std=c99 -MMD -MP -MF $(BUILD_DIR)/ffi_test.d -MT $@ -o $@ $<

macos.app: $(BUNDLE)/Contents/MacOS/factor

$(BUNDLE)/Contents/MacOS/factor: $(EXE_OBJS) $(DLL_OBJS)
	mkdir -p $(BUNDLE)/Contents/MacOS $(BUNDLE)/Contents/Frameworks
	$(TOOLCHAIN_PREFIX)$(CXX) -L. $(EXE_OBJS) $(DLL_OBJS) $(CXXFLAGS) $(LDFLAGS) $(EXE_LDFLAGS) -o $@ $(LIBS)
	ln -sf $(BUNDLE)/Contents/MacOS/factor ./factor
	codesign --force --sign - $(BUNDLE)

$(ENGINE): $(DLL_OBJS)
	$(LINK_ENGINE)

factor-lib: $(ENGINE)

factor-executable: $(EXECUTABLE)

$(EXECUTABLE): $(EXE_OBJS) $(DLL_OBJS)
	$(TOOLCHAIN_PREFIX)$(CXX) -L. $(EXE_OBJS) $(DLL_OBJS) $(CXXFLAGS) $(LDFLAGS) $(EXE_LDFLAGS) -o $@ $(LIBS)

factor-console: $(CONSOLE_EXECUTABLE)

ifneq ($(CONSOLE_EXECUTABLE),$(EXECUTABLE))

$(CONSOLE_EXECUTABLE): $(EXE_OBJS) $(DLL_OBJS)
	$(TOOLCHAIN_PREFIX)$(CXX) -L. $(EXE_OBJS) $(DLL_OBJS) $(CXXFLAGS) $(LDFLAGS) $(CFLAGS_CONSOLE) -o $@ $(LIBS)

endif

factor-ffi-test: $(FFI_TEST_LIBRARY)

$(BUILD_DIR)/gc-tests$(EXE_EXTENSION): vm/tests/gc.cpp $(DLL_OBJS)
	$(TOOLCHAIN_PREFIX)$(CXX) $(CXXFLAGS) $(LDFLAGS) -o $@ $< $(DLL_OBJS) $(LIBS)

# Run with the same CONFIG and build flags used for the VM.
test-vm: $(BUILD_DIR)/gc-tests$(EXE_EXTENSION)
	./$(BUILD_DIR)/gc-tests$(EXE_EXTENSION)

$(BUILD_DIR)/diagnostics-tests$(EXE_EXTENSION): vm/tests/diagnostics.cpp $(DLL_OBJS)
	$(TOOLCHAIN_PREFIX)$(CXX) $(CXXFLAGS) $(LDFLAGS) -o $@ $< $(DLL_OBJS) $(LIBS)

.PHONY: test-diagnostics
test-diagnostics: $(BUILD_DIR)/diagnostics-tests$(EXE_EXTENSION)
	./$(BUILD_DIR)/diagnostics-tests$(EXE_EXTENSION)

test-vm: test-diagnostics

$(BUILD_DIR)/riscv-tests$(EXE_EXTENSION): vm/tests/riscv.cpp vm/riscv.hpp | $(BUILD_DIR)
	$(TOOLCHAIN_PREFIX)$(CXX) $(CXXFLAGS) $(LDFLAGS) -o $@ $<

.PHONY: test-riscv
test-riscv: $(BUILD_DIR)/riscv-tests$(EXE_EXTENSION)
	./$(BUILD_DIR)/riscv-tests$(EXE_EXTENSION)

test-vm: test-riscv

ifneq ($(filter $(BUILD_DIR)/os-unix.o,$(DLL_OBJS)),)
$(BUILD_DIR)/unix-signals-tests$(EXE_EXTENSION): vm/tests/unix_signals.cpp $(DLL_OBJS)
	$(TOOLCHAIN_PREFIX)$(CXX) $(CXXFLAGS) $(LDFLAGS) -o $@ $< $(DLL_OBJS) $(LIBS)

.PHONY: test-unix-signals
test-unix-signals: $(BUILD_DIR)/unix-signals-tests$(EXE_EXTENSION)
	./$(BUILD_DIR)/unix-signals-tests$(EXE_EXTENSION)

test-vm: test-unix-signals
endif

ifneq ($(filter $(BUILD_DIR)/os-windows.o,$(DLL_OBJS)),)
$(BUILD_DIR)/windows-process-wait-tests$(EXE_EXTENSION): vm/tests/windows_process_wait.cpp vm/windows_process_wait.hpp | $(BUILD_DIR)
	$(TOOLCHAIN_PREFIX)$(CXX) $(CXXFLAGS) $(LDFLAGS) -o $@ $< $(LIBS)

.PHONY: test-windows-process-wait
test-windows-process-wait: $(BUILD_DIR)/windows-process-wait-tests$(EXE_EXTENSION)
	./$(BUILD_DIR)/windows-process-wait-tests$(EXE_EXTENSION)

test-vm: test-windows-process-wait
endif

-include $(DEPS)

.SUFFIXES: .mm

endif

clean:
	@echo make clean CONFIG: $(CONFIG)
	@echo make clean BUILD_DIR: $(BUILD_DIR)
	if [ -n "$(BUILD_DIR)" ] && [ "$(BUILD_DIR)" != "/" ]; then \
		rm -f $(BUILD_DIR)/*.o $(BUILD_DIR)/*.d $(BUILD_DIR)/*.gch $(BUILD_DIR)/*-tests $(BUILD_DIR)/*-tests.exe; \
	fi
	rm -f build/*.o build/*.d build/*.gch build/*-tests build/*-tests.exe
	rm -f vm/*.o vm/*.d vm/*.gch
	rm -f factor factor.com factor.exe
	rm -f factor.dll factor.lib factor.dll.lib
	rm -f libfactor.*
	rm -f libfactor-ffi-test.*
	rm -f Factor.app/Contents/MacOS/factor
	rm -f Factor.app/Contents/Frameworks/libfactor.dylib

.PHONY: default factor-executable factor-lib factor-console factor-ffi-test test-vm tags clean help macos.app
.PHONY: linux-riscv-32 linux-riscv-64 linux-x86-32 linux-x86-64 linux-ppc-32 linux-ppc-64 linux-arm-32 linux-arm-64 freebsd-x86-32 freebsd-x86-64 freebsd-arm-64 macos-x86-32 macos-x86-64 macos-x86-fat macos-arm-64 windows-x86-32 windows-x86-64 windows-arm-64
