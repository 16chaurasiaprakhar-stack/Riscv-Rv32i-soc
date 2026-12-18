# Makefile for rv32i_core Phase 4 C/ASM software suite
# Cross-platform: Windows (mingw32-make + cmd.exe) and Linux (make + /bin/sh)
# Optional override: make RISCV_PREFIX=riscv64-unknown-elf-

ESP32_WIN_PREFIX := C:/Users/prakh/AppData/Local/Arduino15/packages/esp32/tools/esp-rv32/2411/bin/riscv32-esp-elf-

ifeq ($(OS),Windows_NT)
  SHELL := cmd.exe
  EXE   := .exe
  ifndef RISCV_PREFIX
    ifneq ($(wildcard $(ESP32_WIN_PREFIX)gcc.exe),)
      RISCV_PREFIX := $(ESP32_WIN_PREFIX)
    else ifneq ($(shell where riscv32-esp-elf-gcc.exe 2>NUL),)
      RISCV_PREFIX := riscv32-esp-elf-
    else ifneq ($(shell where riscv32-unknown-elf-gcc.exe 2>NUL),)
      RISCV_PREFIX := riscv32-unknown-elf-
    else
      RISCV_PREFIX := riscv32-esp-elf-
    endif
  endif
  PYTHON  := python
  MKDIR_P  = if not exist "$(1)" mkdir "$(1)"
  RM_RF    = if exist "$(1)" rmdir /s /q "$(1)"
else
  SHELL := /bin/sh
  EXE   :=
  PYTHON  := $(if $(shell command -v python3 2>/dev/null),python3,python)
  ifndef RISCV_PREFIX
    RISCV_PREFIX := $(strip $(shell $(PYTHON) -c "import shutil,subprocess; cands=('riscv32-unknown-elf-','riscv64-unknown-elf-','riscv-none-elf-','riscv32-esp-elf-'); valid={'rv32i_zicsr_zifencei/ilp32','rv32i_zicsr/ilp32','rv32i/ilp32'}; inst=[p for p in cands if shutil.which(p+'gcc')]; hits=[p for p in inst if any(subprocess.run([p+'gcc','-march='+m,'-mabi=ilp32','-print-multi-directory'],capture_output=True,text=True).stdout.strip() in valid for m in ('rv32i_zicsr_zifencei','rv32i'))]; print(hits[0] if hits else (inst[0] if inst else ''))"))
  endif
  MKDIR_P  = mkdir -p "$(1)"
  RM_RF    = rm -rf "$(1)"
endif

CC      := $(RISCV_PREFIX)gcc$(EXE)
OBJDUMP := $(RISCV_PREFIX)objdump$(EXE)
NM      := $(RISCV_PREFIX)nm$(EXE)

# Auto-select exact -march string matching a soft-float rv32i*/ilp32 multilib
ifndef ARCH_STR
  ARCH_STR := $(strip $(shell $(PYTHON) -c "import subprocess; cc=r'$(CC)'; valid=('rv32i_zicsr_zifencei/ilp32','rv32i_zicsr/ilp32','rv32i/ilp32'); cands=('rv32i_zicsr_zifencei','rv32i'); hits=[a for a in cands if subprocess.run([cc,'-march='+a,'-mabi=ilp32','-print-multi-directory'],capture_output=True,text=True).stdout.strip() in valid]; print(hits[0] if hits else cands[0])"))
endif
MARCH   := -march=$(ARCH_STR) -mabi=ilp32
CFLAGS  := $(MARCH) -Os -Wall -Wextra -Werror -ffreestanding -nostdlib -nostartfiles \
           -fno-builtin -msmall-data-limit=0 -mstrict-align
ASFLAGS := $(MARCH) -x assembler-with-cpp
LDFLAGS := $(MARCH) -T link.ld -nostdlib -nostartfiles -Wl,--no-relax -lgcc

BUILD_DIR := build

PROGS := \
	01_alu_ops \
	02_fibonacci \
	03_quicksort \
	04_crc32 \
	05_matmul_4x4 \
	06_string_mem \
	07_binsearch_lut \
	08_hazard_torture \
	09_trap_suite \
	10_clint_timer_irq \
	11_dhrystone_mini \
	12_softmath_test

NON_TRAP_PROGS := $(filter-out 09_trap_suite,$(PROGS))

ELFS      := $(addprefix $(BUILD_DIR)/,$(addsuffix .elf,$(PROGS)))
IMEM_HEXS := $(addprefix $(BUILD_DIR)/,$(addsuffix .imem.hex,$(PROGS)))
DMEM_HEXS := $(addprefix $(BUILD_DIR)/,$(addsuffix .dmem.hex,$(PROGS)))
DISS      := $(addprefix $(BUILD_DIR)/,$(addsuffix .dis,$(PROGS)))
TOHOSTS   := $(addprefix $(BUILD_DIR)/,$(addsuffix .tohost,$(PROGS)))

.PHONY: all clean verify-isa check-toolchain

all: check-toolchain $(BUILD_DIR) $(ELFS) $(IMEM_HEXS) $(DMEM_HEXS) $(DISS) $(TOHOSTS) verify-isa

check-toolchain:
ifeq ($(strip $(RISCV_PREFIX)),)
	@echo ERROR: No RISC-V GCC found on PATH. Pass RISCV_PREFIX=... && exit 1
endif

$(BUILD_DIR):
	@$(call MKDIR_P,$(BUILD_DIR))

$(BUILD_DIR)/crt0.o: crt0.S | $(BUILD_DIR)
	$(CC) $(ASFLAGS) -c $< -o $@

$(BUILD_DIR)/%.o: %.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/%.o: %.S | $(BUILD_DIR)
	$(CC) $(ASFLAGS) -c $< -o $@

$(BUILD_DIR)/%.elf: $(BUILD_DIR)/%.o $(BUILD_DIR)/crt0.o link.ld
	$(CC) $< $(BUILD_DIR)/crt0.o $(LDFLAGS) -o $@

$(BUILD_DIR)/%.dis: $(BUILD_DIR)/%.elf
	$(OBJDUMP) -d $< > $@

$(BUILD_DIR)/%.tohost: $(BUILD_DIR)/%.elf
	$(PYTHON) -c "import subprocess,sys; out=subprocess.check_output([r'$(NM)','-n',sys.argv[1]],text=True); addrs=[l.split()[0] for l in out.splitlines() if l.split()[-1]=='tohost']; open(sys.argv[2],'w').write('0x'+addrs[0]+'\n')" $< $@

$(BUILD_DIR)/%.imem.hex $(BUILD_DIR)/%.dmem.hex: $(BUILD_DIR)/%.elf $(BUILD_DIR)/%.dis
	$(PYTHON) elf2hex.py $< $(BUILD_DIR)/$*.imem.hex $(BUILD_DIR)/$*.dmem.hex

verify-isa: $(DISS)
ifeq ($(OS),Windows_NT)
	@for %%p in ($(NON_TRAP_PROGS)) do $(PYTHON) elf2hex.py $(BUILD_DIR)/%%p.elf $(BUILD_DIR)/%%p.imem.hex $(BUILD_DIR)/%%p.dmem.hex --dis $(BUILD_DIR)/%%p.dis || exit 1
else
	@set -e; for p in $(NON_TRAP_PROGS); do \
		$(PYTHON) elf2hex.py $(BUILD_DIR)/$$p.elf $(BUILD_DIR)/$$p.imem.hex $(BUILD_DIR)/$$p.dmem.hex --dis $(BUILD_DIR)/$$p.dis; \
	done
endif
	$(PYTHON) elf2hex.py $(BUILD_DIR)/09_trap_suite.elf $(BUILD_DIR)/09_trap_suite.imem.hex $(BUILD_DIR)/09_trap_suite.dmem.hex --dis $(BUILD_DIR)/09_trap_suite.dis --allow-illegal-trap
	@echo [ISA CHECK] All 12 programs verified: 32-bit pure RV32I + Zicsr, zero C/M leaks.

clean:
	@$(call RM_RF,$(BUILD_DIR))
