# serial-test firmware build (bare-metal test image)
CROSS   ?= riscv64-unknown-elf-
CC      = $(CROSS)gcc
OBJDUMP = $(CROSS)objdump
OBJCOPY = $(CROSS)objcopy

MARCH  = rv32im_zicsr
MABI   = ilp32
CFLAGS = -march=$(MARCH) -mabi=$(MABI) -mcmodel=medany -Os -g0 -Wall \
         -ffunction-sections -fdata-sections -fno-builtin -nostdlib \
         -msmall-data-limit=0
LDFLAGS = -T ld/rom.ld -nostdlib -Wl,--gc-sections -Wl,-Map=$(IMAGE).map

OBJS = start.o main.o
IMAGE = test

all: rom.hex $(IMAGE).lst

# ROM base word address: 0x60000000/4 = 0x18000000. $readmemh indexes the
# rom array from 0, so subtract the base and strip CRs.
ROMBASEWORD = 0x18000000

$(IMAGE).elf: $(OBJS)
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $(OBJS)

rom.hex: $(IMAGE).elf
	$(OBJCOPY) -O verilog --verilog-data-width=4 $< $(IMAGE).hex
	python3 hexconv.py $(IMAGE).hex $@

%.lst: %.elf
	$(OBJDUMP) -d $< > $@

start.o: start.S
	$(CC) $(CFLAGS) -c $< -o $@

main.o: main.c
	$(CC) $(CFLAGS) -c $< -o $@

clean:
	rm -f *.o *.elf *.hex *.lst *.map

.PHONY: all clean
