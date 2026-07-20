# QEMU prototype: builds the bring-up sketch and the two schedulers.
# Quit QEMU: Ctrl-A then x.

CC        := clang
TARGET    := aarch64-none-elf
CFLAGS    := --target=$(TARGET) -ffreestanding -nostdlib -Wall -Wextra
LDFLAGS   := -fuse-ld=lld -Wl,-T,linker.ld -Wl,--build-id=none -nostdlib
QEMU      := qemu-system-aarch64
QEMUFLAGS := -machine virt -cpu cortex-a53 -nographic

all: build/boot.elf

build:
	mkdir -p build

build/%.elf: %.S linker.ld | build
	$(CC) $(CFLAGS) $(LDFLAGS) $< -o $@

run: build/boot.elf
	$(QEMU) $(QEMUFLAGS) -kernel $<

# Halt at start and wait for a debugger on port 1234.
debug: build/boot.elf
	$(QEMU) $(QEMUFLAGS) -kernel $< -S -s

# Cooperative scheduler.
run-sched: build/sched.elf
	$(QEMU) $(QEMUFLAGS) -kernel $<

# Preemptive scheduler.
run-sched-pre: build/sched_preempt.elf
	$(QEMU) $(QEMUFLAGS) -kernel $<

clean:
	rm -rf build

.PHONY: all run debug run-sched run-sched-pre clean
