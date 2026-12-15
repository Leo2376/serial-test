# serial-test — System Architecture & Memory Map

Vivado 2025.2 (`/home/leo/prj/2025.2/Vivado/bin/vivado`). Two supported boards,
selected at build time with `-tclargs arty|nexys4ddr`:

| Board | Part   | DRAM        | Top                  | MIG prj           | XDC              |
|-------|--------|-------------|----------------------|-------------------|------------------|
| Arty A7-35T (default) | xc7a35ticsg324-1L | DDR3 MT41K128M16 | `fpga/top_arty.sv`   | `fpga/mig_a7_35t.prj` | `fpga/arty.xdc`  |
| Nexys4 DDR (validated on board) | xc7a100tcsg324-1 | DDR2 MT47H64M16HR-25E | `fpga/top_n4ddr.sv` | `fpga/mig_n4ddr.prj` | `fpga/nexys4ddr.xdc` |

The SoC RTL (`rtl/`) is identical for both boards; only the top instantiates a
different MIG (DDR3 vs DDR2, 14-bit vs 13-bit address port) and different pins.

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
| `0x4000_0000–0x4FFF_FFFF` | 256 MB (Arty DDR3) / 128 MB (Nexys4 DDR2) | DDR via MIG (through the serial link pair) | AXI4 (cached) |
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
- Kernel `.data`/`.bss` (incl. `pxCriticalNesting` at `0x6005_0000` — poke it
  and the image dies) is in scratch BRAM `0x6005_0000–0x6005_1973`; the C
  stack is `0x6005_1980–0x6005_297F`; free scratch from `0x6005_2980`.

### UART console

The image echoes UART RX and accepts `r <hexaddr>` / `w <hexaddr> <hexval>`
peek/poke commands (see README). RX is interrupt-driven: the UART raises the
machine-external interrupt while a byte is pending, and
`freertos_risc_v_application_interrupt_handler` (overriding the port's
spin-forever weak default — it hung the CPU on the first byte) drains RBR
into a ring buffer that the console task consumes.
- The bare-metal/FreeRTOS DDR test region sits at `0x4004_0000`, **past the 64 KB heap**:
  firmware must never overlap the test region with the heap (an earlier build placed the
  test loop at 0x4000_0000 and corrupted the TCBs, which surfaced as a load fault in
  `xTaskIncrementTick` reading a garbage `uxPriority`).
- All DDR accesses go through the dcache (write-through, no uncacheable DDR window; the
  peripheral AXI decoder has no route to DDR).

## Clocking (FPGA top, fpga/top_arty.sv / fpga/top_n4ddr.sv)

- 100 MHz board osc → top-level MMCM → `clk_sys` 50 MHz: CPU, peripherals,
  boot ROM, serial_link #1 (link clock + registers).
- **Bring-up lesson:** the MMCM feedback loop (`CLKFBOUT` → `CLKFBIN`) must be
  wired explicitly — an unconnected feedback leaves `locked` never asserted and
  the CPU in permanent reset. The reset synchronizer shifts in 1s (release)
  after lock, not 0s.
- serial_link #2 link clock = **MIG `ui_clk`** (generated inside the MIG).
  The two instances share no clock tree; the slink's own `apb_cdc` crosses its
  register accesses from `clk_sys`.
- DDR AXI (serial_link #2 `axi_out`) is in the `ui_clk` domain, so the
  SoC→MIG bridge is a pure **AXI data width converter (32↔128)**,
  instantiated as `axi_dwc` in both tops; no clock converter needed. The MIG's
  4-bit `bid`/`rid` are tied/unconnected — the CVA5 adapter only uses
  `rid[2:0]`.
- The MIG `sys_rst` is **active low**; the tops feed `cpu_resetn` directly
  (an inverted reset made the MIG calibrate only while the button was held).
- Reset: `clk_sys` reset synchronized from the PLL lock; `clk_link2` reset from
  the MIG's `ui_clk_sync_rst`.
- **Build numbers:** Arty — 100 MHz input, MIG PLL → 325 MHz memory clock →
  `ui_clk` 81.25 MHz; MMCM also produces the 200 MHz `clk_ref_i`. Nexys4 DDR —
  MIG prj from Digilent's own Nexys4DDR demo, ~300 MHz memory clock →
  `ui_clk` ~75 MHz. DDR2 (Nexys4 DDR) has no dedicated reset pin.
- **Memory macros:** boot ROM and 64 KB scratch RAM use registered (BRAM)
  reads — async reads inferred ~17k LUTRAM cells and exceeded the A7-35T's
  9600-cell budget; ROM wishbone ack is 2 cycles, AXI-Lite read 3 cycles.
  ROM contents come from `fw/rom.hex` via the `ROM_HEX_FILE` verilog define
  (an absolute path set by `fpga/build.tcl` — a bare `$readmemh` resolves
  against the synth run dir and fails silently).
- **IF timing:** the back-to-back links' forwarded `ddr_rcv_clk`/`clk_slow`
  (link clock ÷ 8 at the `tx_phy_clk_div` reset value) are declared as
  generated clocks; each link is one asynchronous clock group.
- **UART RX:** the oversampling counter needs 10 bits
  (`$clog2(3*BIT_CYCLES/2)`), not 9 — a truncated 1.5-bit load sampled one bit
  early and the stop-bit check always failed. RX is interrupt-driven with a
  64-byte ring buffer in `fw/frtos/main.c` (the FreeRTOS port's weak interrupt
  default spins forever and hung the CPU on the first byte).

## Simulation clocking

In the testbench both link clocks derive from independent testbench-generated
clocks (50 MHz, independent phase), matching the "no shared clocks" rule; the
DDR model runs on the link #2 clock.
## Serial link configuration

- `NumChannels=2`, `NumLanes=8`, `EnDdr=1` → 16 bits/channel/cycle @ link clock, 36 IF wires
  per direction pair (2 ch × (8 ddr_o + 8 ddr_i + fwd clk out + fwd clk in) = 36).
- AXI payload 32-bit data width (matches CPU; more cycles per beat, fine).
- `NumCredits=8` default on both sides; registers brought up like TB `start_link()`:
  CTRL 0x300 → 0x302 → 0x303 → 0x03, poll ISOLATED (0x4).
- Reg file clock = local clk, `NoRegCdc=1`.

## Simulation

Two flows:

- **Verilator (primary, validated)**: `sim/all_files.txt` is the dependency-ordered
  source list; `build.sh` compiles with `-DPC_TRACE` into `obj_dir/vsim`. The
  testbench decodes the UART TX stream and prints the boot banner and the DDR
  test rounds. Run time ~2.5 min wall for 80 ms of simulated time.
- **xsim (Vivado 2025.2)**: the same RTL; the MIG is replaced by
  `rtl/ax_ram_model.sv` (AXI4 slave RAM model, same port shape as the MIG shim),
  which is only used in simulation. xsim needs the same include dirs as the
  Verilator flow (`serial_link/src/include`, the bender checkout includes).

Validated result (both heap placements):

- UART boot banner `serial-test FreeRTOS boot`, `scheduler start`.
- FreeRTOS timer ticks + ISR with cached-DDR read-modify-write: pass.
- `[ddr round 00000000 err=00000000]`: 4 KB write + readback through the
  serial-link pair into the DDR model with zero errors.

Known firmware pitfall: the DDR test region (`0x4004_0000`) must stay clear of
the FreeRTOS heap (`0x4000_0000`, 64 KB). Overlap corrupts the TCBs and shows up
as a deterministic load fault in `xTaskIncrementTick` (garbage `uxPriority`),
not as a data error.

## Hardware bring-up status

Validated on a real Nexys4 DDR board (see README "Hardware bring-up" for the
full log of fixes): UART banner + FreeRTOS ticks + zero-error DDR rounds
through the full CPU → serial-link-pair → AXI width converter → DDR2 MIG path,
plus interactive peek/poke into DDR2 (`w 40080000 deadc0de` / `r 40080000` →
`deadc0de`). Program with
`openFPGALoader -b nexys_a7_100 fpga/build/serial_test_n4ddr.bit`;
console on the board's USB-UART, 115200 8N1.

The Arty A7-35T bitstream has not been rebuilt since the bring-up fixes (MMCM
feedback, reset synchronizer, MIG `sys_rst` polarity, BRAM reads); rebuild it
with `vivado -mode batch -source fpga/build.tcl -tclargs arty` before
attempting Arty hardware.
