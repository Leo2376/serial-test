# Arty A7-35T pin constraints for serial_test SoC.
# DDR3 pins come from the MIG's own generated constraints (mig_a7_35t.prj).

set_property -dict {PACKAGE_PIN E3   IOSTANDARD LVCMOS33} [get_ports clk100]
create_clock -period 10.000 -name sys_clk [get_ports clk100]
# clk100 also drives the MIG's internal PLL, which the MIG XDC pins to the
# DDR3 PHY clock regions (PHASER X1Y0..X1Y3) below the E3 IOB region; route
# on the global clock backbone instead (Place 30-172).
set_property CLOCK_DEDICATED_ROUTE BACKBONE [get_nets clk100_IBUF]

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
