# serial-test — System Architecture & Memory Map

FPGA: Arty A7-35T (xc7a35ticsg324-1L), Vivado 2025.2 (`/home/leo/prj/2025.2/Vivado/bin/vivado`)

## Top-level data path

```
            0x6000_xxxx                       0x4000_xxxx (cacheable)
ROM(WB) ─┐                          ┌──> serial_link #1 ──36 IF wires──> serial_link #2 ──> DDR3 MIG (AXI)
UART     ├─ AXI-Lite decode ── m_axi│         axi_in        (2ch x (8+8+clk+clk))  axi_out      ui AXI
TIMER    ├─ (peripheral bus)        │         (AXI4)                                     (AXI4-256)
SLINK #1 ┘   (uncached)             │
                                    └── mem port (cache misses) ── axi_adapter ──^
                                         (I$/D$ miss path, addr 0x4000_0000+)
```

- CPU: CVA5 RV32IM (FPU off for area), M-mode, sync active-high `rst`, boot at ROM base.
- Caches: I$ 8 KB + D$ 8 KB (`LINES=512, LINE_W=4, WAYS=1`), cacheable range = DDR only.
- Cache-miss path: CVA5 top-level `mem` port → `cva5/apu/busses/axi_adapter.sv` (NUM_CORES=1) → AXI4 → serial_link #1 `axi_in`.
- Uncached fetch: CVA5 `INCLUDE_IBUS` (Wishbone) → ROM.
- Uncached loads/stores: `m_axi` (AXI, single-beat) → local AXI-Lite decode.
- No shared clock between the two serial_link instances beyond the IF wires:
  each instance has its own `clk_sl` (generated, one from sys PLL directly, one from a second
  PLL/BUFG branch with independent phase), TX forwards its own `ddr_rcv_clk_o` to the peer's RX,
  exactly as `serial_link/test/tb_axi_slink.sv` does.

## Memory map (32-bit)

| Range                  | Size  | Slave                              | Port          |
|------------------------|-------|------------------------------------|---------------|
| `0x0000_0000–0x0000_FFFF` | reserved | —                              | —             |
| `0x4000_0000–0x4FFF_FFFF` | 256 MB | DDR3 via MIG (via serial link pair) | AXI4 (cached) |
| `0x6000_0000–0x6000_3FFF` | 16 KB | Boot ROM (BRAM, FreeRTOS image)    | Wishbone (ibus) |
| `0x6001_0000–0x6001_00FF` |       | UART 8N1 (THR/RBR @0x0, LSR @0x5)  | AXI-Lite      |
| `0x6002_0000–0x6002_00FF` |       | CLINT: mtime @0x00, mtimecmp @0x08, msip @0x10 | AXI-Lite |
| `0x6003_0000–0x6003_00FF` |       | serial_link #1 APB config regs     | AXI-Lite→APB  |
| `0x6004_0000–0x6004_00FF` |       | serial_link #2 APB config regs (diagnostic) | AXI-Lite→APB |
| `0x6005_0000–0x6005_FFFF` | 64 KB | Scratch BRAM (uncached data / stack spare) | AXI-Lite |

Reset vector: `0x6000_0000`. Interrupts: machine timer from CLINT, UART rx irq (bit 2 of m_interrupt.ext).

### Firmware memory usage (validated in simulation)

- FreeRTOS heap (`ucHeap`, 64 KB, heap_4) and all task TCBs/stacks live at `0x4000_0000+`
  (`.freertos_heap` in DDR, cached through the dcache — write-through).
- The bare-metal/FreeRTOS DDR test region sits at `0x4004_0000`, **past the 64 KB heap**:
  firmware must never overlap the test region with the heap (an earlier build placed the
  test loop at 0x4000_0000 and corrupted the TCBs, which surfaced as a load fault in
  `xTaskIncrementTick` reading a garbage `uxPriority`).
- All DDR accesses go through the dcache (write-through, no uncacheable DDR window; the
  peripheral AXI decoder has no route to DDR).

## Clocking

- 100 MHz Arty osc → MMCM → `sys_clk` 50 MHz (CPU, peripherals, MIG ui via MIG's own ui_clk).
- serial_link #1 link clock: sys_clk 50 MHz domain A.
- serial_link #2 link clock: second MMCM output 50 MHz, phase-shifted (independent phase), so the
  two instances share no clock tree.
- MIG: sys clk 200 MHz ref / input 100 MHz, ui_clk ~81.25 MHz? (Use MIG default for 35T: DDR3
  400 MHz? Arty SDRAM MT41K128M16 on 35T: 400 MHz max. Use 400 MHz, ui_clk 100 MHz, 4:1.)
  AXI clock converter between serial_link #2 axi_out (50 MHz domain B) and MIG ui_clk.

## Serial link configuration

- `NumChannels=2`, `NumLanes=8`, `EnDdr=1` → 16 bits/channel/cycle @ link clock, 36 IF wires
  per direction pair (2 ch × (8 ddr_o + 8 ddr_i + fwd clk out + fwd clk in) = 36).
- AXI payload 32-bit data width (matches CPU; more cycles per beat, fine).
- `NumCredits=8` default on both sides; registers brought up like TB `start_link()`:
  CTRL 0x300 → 0x302 → 0x303 → 0x03, poll ISOLATED (0x4).
- Reg file clock = local clk, `NoRegCdc=1`.

## Simulation

xsim (Vivado 2025.2) — serial_link and CVA5 need full SystemVerilog (interfaces, type params).
For the sim top, MIG is replaced by a simple AXI4 slave RAM model with the same UI port shape;
the real MIG is instantiated only in the synth/bitstream build.
