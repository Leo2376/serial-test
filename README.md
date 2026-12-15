# serial-test

An FPGA test system that exercises a RISC-V CPU running FreeRTOS against DDR
memory through a **die-to-die serial link pair** (PULP `serial_link`), used as
the back-end of a memory controller chain. Runs on the Digilent **Arty A7-35T**
(DDR3) and **Nexys4 DDR** (DDR2).

## The experiment

```
┌──────────────────────────────────────────────────────────────────────────┐
│                      FPGA fabric (Artix-7)                               │
│                                                                          │
│  PC ◄──115200 8N1──► UART ──┐                                            │
│  (peek/poke console)        │ AXI-Lite                                   │
│                             ▼                                            │
│                    ┌──────────────────┐   ┌─────────────────────────┐    │
│  boot ROM 16 KB    │  AXI-Lite        ├───► CLINT: mtime/mtip     │      │
│  (Wishbone ibus)   │  decoder         │   │ (timer tick interrupt)  │    │
│  ◄── wishbone ──┐  │  0x6000–0x6005   │   └─────────────────────────┘    │
│                 │  └──┬───────────────┘                                  │
│        ┌────────┴─────▼──────┐                                           │
│        │     CVA5 RV32IM     │                                           │
│        │   8KB I$   8KB D$   │  write-through cache, DDR window          │
│        │     (FreeRTOS)      │                                           │
│        └──────────┬──────────┘                                           │
│                   │ cache misses + uncached stores/loads (AXI4, 32-bit)  │
│                   ▼                                                      │
│        ┌──────────────────┐                                              │
│        │  serial_link #1  │  "host" die — clk_sys 50 MHz                 │
│        └────────┬─────────┘  APB regs @ 0x6003_xxxx                      │
│                 │                                                        │
│                 │  36 IF wires: 2 channels × 8 lanes (ddr_o/ddr_i)       │
│                 │  + forwarded ddr_rcv_clk — the ONLY things crossing    │
│                 │  ═════ NO shared clock, no phase reference ═════       │
│                 ▼                                                        │
│        ┌──────────────────┐                                              │
│        │  serial_link #2  │  "remote" die — clk: MIG ui_clk (~75 MHz)    │
│        └────────┬─────────┘  APB regs @ 0x6004_xxxx                      │
│                 │ AXI4 32-bit, 4-bit IDs (DDR master)                    │
│                 ▼                                                        │
│        ┌──────────────────┐                                              │
│        │ axi_dwc 32b↔128b │  ui_clk domain                               │
│        └────────┬─────────┘                                              │
│                 │ AXI4 128-bit                                           │
│                 ▼                                                        │
│        ┌──────────────────┐                                              │
│        │  DDR2/DDR3 MIG   │  300/333 MHz memory clock                    │
│        └────────┬─────────┘                                              │
│                 ▼                                                        │
│          DDR2 / DDR3 memory chips                                        │
│                                                                          │
│  one round: fill 4KB pattern ─► slink#1 ─► IF ─► slink#2 ─► dwc ─► MIG   │
│  ─► DDR; read back, compare ─► [ddr round N err=00000000]                │
└──────────────────────────────────────────────────────────────────────────┘
```

### Serial-link IF signal list (2 channels × 8 lanes = 36 wires)

The `slink` instances are generated with `NumChannels=2`, `NumLanes=8`,
`EnDdr=1` (from `slink_reg_pkg`). Each instance exposes exactly this IF, and
the two are wired peer-to-peer (`slink2_ddr_i = slink1_ddr_o`, etc.):

| Signal (per instance) | Width | Dir (host ⇄ remote) | Role |
|-----------------------|-------|---------------------|------|
| `ddr_o[ch][lane]`     | 2×8   | out (TX data)       | serialized AXI flit payload, one bit per lane, DDR-muxed (2 bits per `clk_slow` period: `data_lo`/`data_hi`) |
| `ddr_i[ch][lane]`     | 2×8   | in (RX data)        | the peer's `ddr_o`, sampled with the forwarded clock |
| `ddr_rcv_clk_o[ch]`   | 2×1   | out (fwd clock)     | source-synchronous receive clock for the **peer's** `ddr_i`; toggle FF at `clk_i / clk_div` (reset value 8) |
| `ddr_rcv_clk_i[ch]`   | 2×1   | in (fwd clock)      | clocks this instance's RX samplers — comes from the peer |

**Total: 2 × (8 + 8 + 1 + 1) = 36 wires.** Nothing else crosses — no reset,
no APB, no shared clock. Each instance's clock (`clk_sys` for #1, MIG `ui_clk`
for #2) is completely independent; the peer recovers bit alignment purely from
the forwarded clock, so the 36 wires are the only coupling between the two
"dies". In this experiment they are plain fabric nets; in a 2-die system they
would be the die-to-die pads.

## Status

| Goal | Status |
|------|--------|
| 1. RTL + Vivado TCL, memory map, submodules | **done** — see `docs/ARCHITECTURE.md` |
| 2. FreeRTOS ROM image for the memory map | **done** — `fw/` (bare-metal) and `fw/frtos/` (FreeRTOS) |
| 3. Simulation: UART boot + DDR peek/poke | **done** — Verilator flow, boot + DDR test + console round-trip |
| 4. Vivado bitstream | **done** — Arty A7-35T and Nexys4 DDR; **Nexys4 DDR validated on board** (see below) |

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

## UART console (interactive)

The FreeRTOS image runs a console on the UART (115200 8N1, same port as the
banner). Typed characters are echoed; commands are CR/LF terminated:

```
r 60053000              # peek: print the 32-bit word at 0x60053000
w 60053000 12345678     # poke: write 0x12345678 there
```

- RX is interrupt-driven: the UART machine-external IRQ drains RBR into a
  small ring buffer (`freertos_risc_v_application_interrupt_handler`), the
  console task consumes it.
- Addresses are raw physical addresses — poking kernel data will crash the
  image (it only recovers on reset). FreeRTOS `.data`/`.bss` occupies
  `0x6005_0000–0x6005_1973`, the C stack `0x6005_1980–0x6005_297F`; free
  scratch space starts at `0x6005_2980`. DDR peek/poke: `0x4000_0000+`.
- Validated in simulation: poke + peek round-trip returns the written value.

## FPGA build

Two board targets, selected with `-tclargs` (arty is the default):

```
cd fpga
/home/leo/prj/2025.2/Vivado/bin/vivado -mode batch -source build.tcl -notrace                     # Arty A7-35T
/home/leo/prj/2025.2/Vivado/bin/vivado -mode batch -source build.tcl -notrace -tclargs nexys4ddr  # Nexys4 DDR
# outputs: fpga/build/serial_test_arty.bit / fpga/build/serial_test_n4ddr.bit
```

Boards:
- **Arty A7-35T** (`arty`) — xc7a35ticsg324-1L, DDR3 MT41K128M16 (256 MB),
  UART A9/D10, reset C2, LEDs H5/J5/T9/T10.
- **Nexys4 DDR** (`nexys4ddr`) — xc7a100tcsg324-1, DDR2 MT47H64M16 (128 MB),
  UART C4/D4, reset C12, LEDs H17/K15/J13/N14. MIG config derived from
  Digilent's own Nexys4DDR project (part/timings/pins), DDR2 pinout
  cross-checked against LiteX; ~300 MHz memory clock, ~75 MHz `ui_clk`.
  Same SoC, firmware and console on both boards.

- `fpga/mig_a7_35t.prj` — MIG 7-series DDR3 project (MT41K128M16, 16-bit,
  4:1 PHY, native 128-bit AXI4 slave, Arty DDR3 pinout).
- `fpga/top_arty.sv` — board top: 100 MHz osc → PLL → 50 MHz `clk_sys`
  (CPU/peripherals/slink #1); MIG `ui_clk` (~83.3 MHz) drives serial link #2's
  link clock and DDR AXI domain; an `axi_dwidth_converter` (32↔128) bridges the
  SoC's AXI to the MIG in the `ui_clk` domain.
- `fpga/arty_a7_35t.xdc` — clock, UART, LED constraints (DDR3 pins come from
  the MIG's generated constraints, applied unscoped at top level).

### Bring-up notes (validated in the final build)

- **DDR3 pins (Rev C verified).** All 48 DDR3 pins in `mig_a7_35t.prj` were
  cross-checked against the Digilent master XDC, the Arty Rev C schematic and
  LiteX's Arty platform; UART is A9/D10 and reset is C2 (CK_RST, active low).
  The Rev C MIG config also matches Rev D/E boards.
- **AXI width bridge.** The SoC's 32-bit AXI4 goes through an
  `axi_dwidth_converter` (SI 32 / MI 128, ID width 4) in the `ui_clk` domain.
  The generated wrapper has no master-side ID ports — it tracks outstanding
  transactions internally; the MIG sees ID 0. The unused upper ID bits of the
  SoC interface are tied off in `top_arty.sv`.
- **BRAM, not LUTRAM.** The boot ROM and the 64 KB scratch RAM use registered
  (synchronous) reads: with async reads they inferred ~17k LUTRAM cells and
  blew the A7-35T's 9600-cell budget. Read latency is one cycle longer; the
  handshakes are unchanged.
- **Clock plan.** With a 100 MHz `sys_clk_i`, the MIG's internal PLL produces a
  325 MHz memory clock → `ui_clk` = 81.25 MHz (auto-derived; slightly off the
  333.33/83.33 nominal, functionally identical). 200 MHz `clk_ref` for the
  iodelay ctrl comes from the same top-level MMCM (1000 MHz VCO / 5).
- **Serial-link IF timing.** The forwarded `ddr_rcv_clk`/`clk_slow` toggle FFs
  divide each link clock by the `tx_phy_clk_div` RDL reset value (0x8); they
  are declared as generated clocks and each link instance is its own
  asynchronous clock group (the CDC crossings are gray-CDC FIFOs, as
  simulated). `clk100` also drives the MIG's internal PLL, which the MIG pins
  to the DDR3 PHY clock regions — routed on the clock backbone.

## Hardware bring-up (Nexys4 DDR, validated on board)

The bitstream is confirmed working on real hardware (Nexys4 DDR, programmed
with openFPGALoader):

- boot banner, `scheduler start`, `console ready` on UART (115200 8N1)
- FreeRTOS ticks (`[tick N]`) via the CLINT timer interrupt
- `[ddr round N err=00000000]` — DDR2 write/read rounds with zero errors
  through the full path: CPU dcache → serial link #1 → 36-wire IF →
  serial link #2 → AXI width converter → DDR2 MIG
- interactive console: `w 40080000 deadc0de` then `r 40080000` → `deadc0de`
  (real DDR2 poke/peek through the serial links)

Hardware bugs fixed during bring-up (all invisible in the Verilator sim,
which does not instantiate the board tops):

1. MMCM feedback loop (`CLKFBOUT` → `CLKFBIN`) unconnected → never locked.
2. Reset synchronizer inverted → CPU held in permanent reset after lock.
3. MIG `sys_rst` is ACTIVE LOW; the top fed it `~cpu_resetn` — the MIG only
   calibrated while the reset button was held.

## Dependencies

- Verilator (simulation), RISC-V GNU toolchain (`riscv32`/`riscv64-unknown-elf-*`),
- Vivado 2025.2 at `/home/leo/prj/2025.2/Vivado/bin/vivado` (bitstream).
