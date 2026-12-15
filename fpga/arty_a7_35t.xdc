# Arty A7-35T pin constraints for serial_test SoC.
# DDR3 pins come from the MIG's own generated constraints (mig_a7_35t.prj).

set_property -dict {PACKAGE_PIN E3   IOSTANDARD LVCMOS33} [get_ports clk100]
create_clock -period 10.000 -name sys_clk [get_ports clk100]

# UART (PC <-> board FTDI)
set_property -dict {PACKAGE_PIN C4   IOSTANDARD LVCMOS33} [get_ports uart_rx_i]
set_property -dict {PACKAGE_PIN D4   IOSTANDARD LVCMOS33} [get_ports uart_tx_o]

# LEDs
set_property -dict {PACKAGE_PIN H5   IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN J5   IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN T9   IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN T10  IOSTANDARD LVCMOS33} [get_ports {led[3]}]

# Active-low reset button
set_property -dict {PACKAGE_PIN N17  IOSTANDARD LVCMOS33} [get_ports cpu_resetn]

# The two serial_link instances are back-to-back inside the fabric: each
# instance's forwarded ddr_rcv_clk_o feeds the peer's ddr_rcv_clk_i as a
# source-synchronous clock on (mostly) non-dedicated routing. Vivado wants
# these on clock-capable nets; relax the dedicated-route check and tolerate
# CDC timing on the IF wires (identical to the validated simulation setup).
set_property CLOCK_DEDICATED_ROUTE FALSE [get_nets -quiet -filter {NAME =~ *rcv_clk*}]
