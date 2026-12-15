# serial-test

An FPGA test system for the Digilent **Arty A7-35T** that exercises a RISC-V CPU
running FreeRTOS against DDR3 memory through a **die-to-die serial link pair**
(PULP `serial_link`), used as the back-end of a memory controller chain.

```
UART <--> bus <--> CVA5 CPU (8KB I$/D$) <--> bus <--> serial_link <--> serial_link <--> DDR3 MIG
       ROM, CLINT, scratch BRAM        36 IF wires, no shared clocks
```

## Status

| Goal | Status |
|------|--------|
| 1. RTL + Vivado TCL, memory map, submodules | **done** — see `docs/ARCHITECTURE.md` |
| 2. FreeRTOS ROM image for the memory map | **done** — `fw/` (bare-metal) and `fw/frtos/` (FreeRTOS) |
| 3. Simulation: UART boot + DDR peek/poke | **done** — Verilator flow, both goals pass |
| 4. Vivado bitstream for Arty A7-35T | **in progress** — `fpga/` flow, MIG + width converter |

## Repository layout

- `rtl/` — SoC integration: CVA5 wrapper, AXI/APB plumbing, boot ROM, UART,
  CLINT, scratch BRAM, and the simulation-only AXI RAM model.
- `rtl/serial_test_soc.sv` — SoC top: CVA5 + ROM + UART + timer + scratch RAM +
  two `serial_link` instances back-to-back over 36 IF wires (2 channels, 8 lanes,
  16 Gbps target), with **no shared clocks** between the instances beyond the IF
  wires and the forwarded `ddr_rcv_clk`.
- `cva5/`, `serial_link/`, `FreeRTOS-Kernel/` — git submodules.
- `fw/` — bare-metal firmware and the FreeRTOS port (`fw/frtos/`), RISC-V GNU
  toolchain, boot ROM image built from `fw/ld/rom.ld`.
- `tb/tb_serial_test.sv` — simulation top (Verilator + xsim).
- `fpga/` — Vivado project flow: MIG project (`.prj`), board top, XDC, batch
  build script.

## Memory map (summary)

| Range | Slave |
|-------|-------|
| `0x4000_0000+` | DDR3 via MIG through the serial-link pair (cached, write-through) |
| `0x6000_0000` | Boot ROM 16 KB (Wishbone instruction bus) |
| `0x6001_0000` | UART 8N1 |
| `0x6002_0000` | CLINT (`mtime`, `mtimecmp`, `msip`) |
| `0x6003_0000` | serial_link #1 config regs (APB) |
| `0x6004_0000` | serial_link #2 config regs (APB, diagnostics) |
| `0x6005_0000` | Scratch BRAM 64 KB (data/stack) |

See `docs/ARCHITECTURE.md` for the full map, clocking, and firmware usage notes.

## Simulation (Verilator, validated)

```
cd /tmp/vsim            # scratch build dir
/tmp/vsim/build.sh -DPC_TRACE   # builds obj_dir/vsim from sim/all_files.txt
./obj_dir/vsim          # 80 ms sim: UART boot banner + FreeRTOS + DDR test
```

Validated behavior (80 ms sim):

- UART boot banner `serial-test FreeRTOS boot`, then `scheduler start`.
- FreeRTOS ticks firing, timer ISR running with cached-DDR accesses.
- `DDR test start` followed by `[ddr round 00000000 err=00000000]` — a full
  write/readback round over the serial-link pair into the DDR model, zero errors.

Firmware note: the DDR test region is at `0x4004_0000`, past the 64 KB FreeRTOS
heap at `0x4000_0000`. An earlier build placed the test region on top of the
heap, which corrupted the TCBs and produced a deterministic load fault in
`xTaskIncrementTick` — do not move the test region back into the heap area.

## FPGA build (Arty A7-35T)

```
cd fpga
/home/leo/prj/2025.2/Vivado/bin/vivado -mode batch -source build.tcl -notrace
# output: fpga/build/serial_test_arty.bit
```

- `fpga/mig_a7_35t.prj` — MIG 7-series DDR3 project (MT41K128M16, 16-bit,
  4:1 PHY, native 128-bit AXI4 slave, Arty DDR3 pinout).
- `fpga/top_arty.sv` — board top: 100 MHz osc → PLL → 50 MHz `clk_sys`
  (CPU/peripherals/slink #1); MIG `ui_clk` (~83.3 MHz) drives serial link #2's
  link clock and DDR AXI domain; an `axi_dwidth_converter` (32↔128) bridges the
  SoC's AXI to the MIG in the `ui_clk` domain.
- `fpga/arty_a7_35t.xdc` — clock, UART, LED constraints (DDR3 pins come from
  the MIG's generated constraints).

## Dependencies

- Verilator (simulation), RISC-V GNU toolchain (`riscv32`/`riscv64-unknown-elf-*`),
- Vivado 2025.2 at `/home/leo/prj/2025.2/Vivado/bin/vivado` (bitstream).
