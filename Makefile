KERNEL := rv4

QEMU := qemu-system-riscv64
QEMUFLAGS := -machine virt      \
			  -bios none        \
			  -kernel $(KERNEL) \
			  -m 128M           \
			  -smp 1            \
			  -nographic

TOOLCHAIN := riscv64-elf

GDB := gdb
GDBFLAGS := -ex "set architecture riscv:rv64" \
			-ex "target remote localhost:1234"

AS := $(TOOLCHAIN)-as
LD := $(TOOLCHAIN)-ld
ASFLAGS := -march=rv64gc -g
LDFLAGS := -T kernel/kernel.ld

PREAMBLE := kernel/preamble.fth
SRCS := kernel/entry.S
OBJS := $(patsubst %.S,%.o,$(SRCS))

all: $(KERNEL)

run: $(KERNEL)
	$(QEMU) $(QEMUFLAGS)

debug: $(KERNEL)
	$(QEMU) -s -S $(QEMUFLAGS)

gdb: $(KERNEL)
	$(GDB) $(GDBFLAGS) $<

$(KERNEL): $(OBJS)
	$(LD) $(LDFLAGS) -o $@ $<

kernel/entry.o: kernel/entry.S $(PREAMBLE)
	$(AS) -c $(ASFLAGS) $< -o $@

.PHONY: clean
clean:
	rm -f $(KERNEL) $(OBJS)
