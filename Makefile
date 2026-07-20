# AArch64 UEFI application for the Arduino UNO Q (QRB2210).

CC       := clang
CFLAGS   := --target=aarch64-unknown-windows -ffreestanding
QEMU     := qemu-system-aarch64
EFI_CODE := /opt/homebrew/share/qemu/edk2-aarch64-code.fd
EFI_VARS := /opt/homebrew/share/qemu/edk2-arm-vars.fd

ESP    := build/esp
EFIAPP := $(ESP)/EFI/BOOT/BOOTAA64.EFI      # UEFI auto-boots this path
SRCS   := efi_main uefi geni gicv3 irq wdt shell gpio
OBJS   := $(SRCS:%=build/%.o)

all: $(EFIAPP)

build/%.o: src/%.S | build
	$(CC) $(CFLAGS) -c $< -o $@

$(EFIAPP): $(OBJS) | build
	lld-link -subsystem:efi_application -entry:efi_main -nodefaultlib -out:$@ $(OBJS)
	@cp $@ /tmp/b.efi

build:
	mkdir -p $(ESP)/EFI/BOOT

# Writable copy of the UEFI variable store, padded to 64 MiB.
build/vars.fd: | build
	cp $(EFI_VARS) build/vars.fd
	dd if=/dev/zero bs=1 count=0 seek=67108864 of=build/vars.fd 2>/dev/null

# Run under QEMU with real UEFI firmware, the same EFI handoff as on-board.
run: $(EFIAPP) build/vars.fd
	$(QEMU) -machine virt -cpu cortex-a53 -nographic \
	  -drive if=pflash,format=raw,readonly=on,file=$(EFI_CODE) \
	  -drive if=pflash,format=raw,file=build/vars.fd \
	  -drive format=raw,file=fat:rw:$(ESP)

# Stage the image for the board loop (loady in U-Boot, ymodem send, bootefi).
send: $(EFIAPP)
	@cp $(EFIAPP) /tmp/b.efi
	@echo ">> /tmp/b.efi ready. U-Boot: loady -> ymodem send -> bootefi \$$loadaddr"

clean:
	rm -rf build

.PHONY: all run send clean
