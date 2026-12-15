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

## Clocking (FPGA top, fpga/top_arty.sv)

- 100 MHz Arty osc → PLL → `clk_sys` 50 MHz: CPU, peripherals, boot ROM,
  serial_link #1 (link clock + registers).
- serial_link #2 link clock = **MIG `ui_clk`** (~83.3 MHz, generated inside the
  MIG from the 100 MHz board osc). The two instances share no clock tree;
  the slink's own `apb_cdc` crosses its register accesses from `clk_sys`.
- DDR AXI (serial_link #2 `axi_out`) is in the `ui_clk` domain, so the
  SoC→MIG bridge is a pure **AXI data width converter (32↔128)**,
  `fpga/top_arty.sv` instantiates it as `axi_dwc`; no clock converter needed.
- Reset: `clk_sys` reset synchronized from the PLL lock; `clk_link2` reset from
  the MIG's `ui_clk_sync_rst`.
- **Measured build numbers:** with the 100 MHz board osc as `sys_clk_i`, the
  MIG's internal PLL produces a 325 MHz memory clock → `ui_clk` = 81.25 MHz
  (auto-derived; the 100 MHz input can't hit the 333.33/83.33 nominal exactly).
  The top-level MMCM also produces the mandatory 200 MHz `clk_ref_i`
  (1000 MHz VCO / 5). The `clk100` IOB and the MIG's PLL land in different
  clock regions (the MIG XDC pins the PLL to the DDR3 PHY regions), so
  `clk100` is routed on the clock backbone (`CLOCK_DEDICATED_ROUTE BACKBONE`).
- **Memory macros:** boot ROM and 64 KB scratch RAM use registered (BRAM)
  reads — async reads inferred ~17k LUTRAM cells and exceeded the A7-35T's
  9600-cell budget; ROM wishbone ack is 2 cycles, AXI-Lite read 3 cycles.
- **IF timing:** the back-to-back links' forwarded `ddr_rcv_clk`/`clk_slow`
  (link clock ÷ 8 at the `tx_phy_clk_div` reset value) are declared as
  generated clocks; each link is one asynchronous clock group. Final routed
  timing: WNS +0.46 ns, zero failing endpoints.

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
