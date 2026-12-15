# Project-based flow: MIG IP + AXI width converter + synth + P&R + bitstream.
# Run:  vivado -mode batch -source build.tcl -notrace [-tclargs <board>]
#       board: arty (default, A7-35T DDR3) | nexys4ddr (A7-100T DDR2)
set script_dir [file normalize [file dirname [info script]]]
set repo       [file normalize "$script_dir/.."]
set board      "arty"
if {$argc >= 1} { set board [lindex $argv 0] }
switch -exact -- $board {
    arty {
        set part      xc7a35ticsg324-1L
        set top       top_arty
        set xdc       arty_a7_35t.xdc
        set mig_prj   mig_a7_35t.prj
        set mig_mod   ddr3_mig
        set proj      serial_test_arty
    }
    nexys4ddr {
        set part      xc7a100tcsg324-1
        set top       top_n4ddr
        set xdc       nexys4ddr.xdc
        set mig_prj   mig_n4ddr.prj
        set mig_mod   ddr2_mig
        set proj      serial_test_n4ddr
    }
    default { puts "unknown board '$board' (use arty|nexys4ddr)"; exit 1 }
}
set outdir     "$script_dir/build"
file mkdir $outdir
cd $script_dir

create_project -force $proj $outdir/$proj -part $part

# ---- RTL sources -----------------------------------------------------
set sim_list "$repo/sim/all_files.txt"
set fl [list]
set fh [open $sim_list r]; set data [string trim [read $fh]]; close $fh
foreach f [split [string map {"\n" " "} $data] " "] {
    if {[string match "*/tb/*" $f] || [string match "*/test_benches/*" $f]} continue
    if {[string match "*rand_id_queue*" $f] || [string match "*rand_verif*" $f]} continue
    if {[file exists $f]} { lappend fl $f }
}
add_files -fileset sources_1 $fl
add_files -fileset sources_1 "$script_dir/$top.sv"
# Boot ROM image: without this the $readmemh in rom_wb.sv fails silently
# (Synth 8-4445) and the ROM ends up all-NOPs -> dead board.
add_files -fileset sources_1 "$repo/fw/rom.hex"
# $readmemh resolves "rom.hex" against the synth run dir, where it does not
# exist; point the ROM at the absolute image path via a define instead.
set_property verilog_define [list ROM_HEX_FILE=\"$repo/fw/rom.hex\"] [current_fileset]
# keep the manually ordered list (all_files.txt is dependency-ordered,
# top added last); do NOT let Vivado re-sort/prune it
set_property source_mgmt_mode DisplayOnly [current_project]
set_property top $top [current_fileset]

# include dirs for packages that use `include "axi/typedef.svh" etc.
set SL "$repo/serial_link"
set_property include_dirs [list \
    "$SL/src/include" "$SL/src/regs" \
    "$SL/.bender/git/checkouts/apb-0fe75091e8985ab9/include" \
    "$SL/.bender/git/checkouts/axi-027f4d374c643ffc/include" \
    "$SL/.bender/git/checkouts/common_cells-9e3acfffbc037bc7/include" \
    "$SL/.bender/git/checkouts/axi_stream-f735fbbf909d68c9/include" \
] [current_fileset]

# ---- MIG 7-series (native 128-bit AXI4; DDR3 on arty, DDR2 on nexys4ddr)
create_ip -name mig_7series -vendor xilinx.com -module_name $mig_mod
set_property -dict [list \
    CONFIG.XML_INPUT_FILE [file normalize "$script_dir/$mig_prj"] \
] [get_ips $mig_mod]
generate_target all [get_ips $mig_mod]

# ---- AXI data width converter 32 (SoC) <-> 128 (MIG), ui_clk domain ---
create_ip -name axi_dwidth_converter -vendor xilinx.com -module_name axi_dwc
set_property -dict [list \
    CONFIG.PROTOCOL {AXI4} \
    CONFIG.SI_DATA_WIDTH {32} \
    CONFIG.MI_DATA_WIDTH {128} \
    CONFIG.SI_ID_WIDTH {4} \
] [get_ips axi_dwc]
generate_target all [get_ips axi_dwc]

add_files -fileset constrs_1 "$script_dir/$xdc"
# The MIG's own XDC is processed scoped to the IP cell, where get_ports
# resolves to netlist pins and PACKAGE_PIN/IOSTANDARD cannot be set
# (CRITICAL WARNING Netlist 29-160, then Place 30-69 unplaced IOBUFs).
# Add it unscoped to the top-level constraints as well: the top's ddr*_*
# port names match the MIG's, so the pin locations apply directly.
set xdc_mig [lindex [glob -nocomplain \
    "$outdir/$proj/$proj.gen/sources_1/ip/$mig_mod/$mig_mod/user_design/constraints/$mig_mod.xdc" \
    "$outdir/$proj.gen/sources_1/ip/$mig_mod/$mig_mod/user_design/constraints/$mig_mod.xdc"] 0]
if {$xdc_mig eq ""} { puts "MIG XDC not found"; exit 1 }
add_files -fileset constrs_1 $xdc_mig
set_property top $top [current_fileset]

# ---- synth + P&R + bitstream -----------------------------------------
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {
    puts "SYNTH FAILED"; exit 1
}
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
set prog [get_property PROGRESS [get_runs impl_1]]
puts "IMPL PROGRESS: $prog"
if {$prog ne "100%"} { puts "IMPL FAILED"; exit 1 }

set bitfile [lindex [glob -nocomplain \
    "$outdir/$proj/$proj.runs/impl_1/*.bit" \
    "$outdir/$proj.runs/impl_1/*.bit"] 0]
if {$bitfile eq ""} { puts "bitstream not found"; exit 1 }
file copy -force $bitfile "$outdir/${proj}.bit"
puts "BUILD DONE: $outdir/${proj}.bit"
