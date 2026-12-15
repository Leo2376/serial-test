# Arty A7-35T pin constraints for serial_test SoC.
# DDR3 pins come from the MIG's own generated constraints (mig_a7_35t.prj).

set_property -dict {PACKAGE_PIN E3   IOSTANDARD LVCMOS33} [get_ports clk100]
create_clock -period 10.000 -name sys_clk [get_ports clk100]
# clk100 also drives the MIG's internal PLL, which the MIG XDC pins to the
# DDR3 PHY clock regions (PHASER X1Y0..X1Y3) below the E3 IOB region; route
# on the global clock backbone instead (Place 30-172).
set_property CLOCK_DEDICATED_ROUTE BACKBONE [get_nets clk100_IBUF]

# ---------------------------------------------------------------------------
# Back-to-back serial_link forwarded clocks.
# ddr_rcv_clk_o and clk_slow are toggle FFs clocked by each link's own clk_i,
# dividing it by tx_phy_clk_div (RDL reset value 0x8, firmware leaves it
# at reset): forwarded period = 8 x link-clock period. The peer samples the
# 36 IF wires with the forwarded clock; every crossing between the link
# clock domains is intentionally asynchronous (gray CDC FIFOs, validated in
# simulation), so declare one async group per link instance.
# ---------------------------------------------------------------------------
create_generated_clock -name fwd_h0 -divide_by 8 \
  -source [get_pins {u_soc/u_slink_host/gen_phy_channels[0].i_slink_phys_layer/i_serial_link_physical_tx/ddr_rcv_clk_o_reg/C}] \
  [get_pins {u_soc/u_slink_host/gen_phy_channels[0].i_slink_phys_layer/i_serial_link_physical_tx/ddr_rcv_clk_o_reg/Q}]
create_generated_clock -name fwd_h1 -divide_by 8 \
  -source [get_pins {u_soc/u_slink_host/gen_phy_channels[1].i_slink_phys_layer/i_serial_link_physical_tx/ddr_rcv_clk_o_reg/C}] \
  [get_pins {u_soc/u_slink_host/gen_phy_channels[1].i_slink_phys_layer/i_serial_link_physical_tx/ddr_rcv_clk_o_reg/Q}]
create_generated_clock -name fslow_h0 -divide_by 8 \
  -source [get_pins {u_soc/u_slink_host/gen_phy_channels[0].i_slink_phys_layer/i_serial_link_physical_tx/clk_slow_reg/C}] \
  [get_pins {u_soc/u_slink_host/gen_phy_channels[0].i_slink_phys_layer/i_serial_link_physical_tx/clk_slow_reg/Q}]
create_generated_clock -name fslow_h1 -divide_by 8 \
  -source [get_pins {u_soc/u_slink_host/gen_phy_channels[1].i_slink_phys_layer/i_serial_link_physical_tx/clk_slow_reg/C}] \
  [get_pins {u_soc/u_slink_host/gen_phy_channels[1].i_slink_phys_layer/i_serial_link_physical_tx/clk_slow_reg/Q}]
create_generated_clock -name fwd_r0 -divide_by 8 \
  -source [get_pins {u_soc/u_slink_remote/gen_phy_channels[0].i_slink_phys_layer/i_serial_link_physical_tx/ddr_rcv_clk_o_reg/C}] \
  [get_pins {u_soc/u_slink_remote/gen_phy_channels[0].i_slink_phys_layer/i_serial_link_physical_tx/ddr_rcv_clk_o_reg/Q}]
create_generated_clock -name fwd_r1 -divide_by 8 \
  -source [get_pins {u_soc/u_slink_remote/gen_phy_channels[1].i_slink_phys_layer/i_serial_link_physical_tx/ddr_rcv_clk_o_reg/C}] \
  [get_pins {u_soc/u_slink_remote/gen_phy_channels[1].i_slink_phys_layer/i_serial_link_physical_tx/ddr_rcv_clk_o_reg/Q}]
create_generated_clock -name fslow_r0 -divide_by 8 \
  -source [get_pins {u_soc/u_slink_remote/gen_phy_channels[0].i_slink_phys_layer/i_serial_link_physical_tx/clk_slow_reg/C}] \
  [get_pins {u_soc/u_slink_remote/gen_phy_channels[0].i_slink_phys_layer/i_serial_link_physical_tx/clk_slow_reg/Q}]
create_generated_clock -name fslow_r1 -divide_by 8 \
  -source [get_pins {u_soc/u_slink_remote/gen_phy_channels[1].i_slink_phys_layer/i_serial_link_physical_tx/clk_slow_reg/C}] \
  [get_pins {u_soc/u_slink_remote/gen_phy_channels[1].i_slink_phys_layer/i_serial_link_physical_tx/clk_slow_reg/Q}]

set_clock_groups -asynchronous -name slink_cdc \
  -group [get_clocks {sys_clk clk_sys clk_ref200}] \
  -group [get_clocks clk_pll_i] \
  -group [get_clocks {fwd_h0 fwd_h1 fslow_h0 fslow_h1}] \
  -group [get_clocks {fwd_r0 fwd_r1 fslow_r0 fslow_r1}]

# UART (PC <-> board FTDI FT2232, channel A).
# Digilent master XDC / Arty A7 schematic: uart_txd_in = A9 (FTDI TX -> FPGA),
# uart_rxd_out = D10 (FPGA -> FTDI RX).
set_property -dict {PACKAGE_PIN A9   IOSTANDARD LVCMOS33} [get_ports uart_rx_i]
set_property -dict {PACKAGE_PIN D10  IOSTANDARD LVCMOS33} [get_ports uart_tx_o]

# LEDs
set_property -dict {PACKAGE_PIN H5   IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN J5   IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN T9   IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN T10  IOSTANDARD LVCMOS33} [get_ports {led[3]}]

# Red RESET button (Arty A7 schematic: CK_RST net, ball C2 = IO_L16P_T2_35;
# active-low: high at rest, low when pressed)
set_property -dict {PACKAGE_PIN C2   IOSTANDARD LVCMOS33} [get_ports cpu_resetn]

# The two serial_link instances are back-to-back inside the fabric: each
# instance's forwarded ddr_rcv_clk_o feeds the peer's ddr_rcv_clk_i as a
# source-synchronous clock on (mostly) non-dedicated routing. Vivado wants
# these on clock-capable nets; relax the dedicated-route check and tolerate
# CDC timing on the IF wires (identical to the validated simulation setup).
set_property CLOCK_DEDICATED_ROUTE FALSE [get_nets -quiet -filter {NAME =~ *rcv_clk*}]
