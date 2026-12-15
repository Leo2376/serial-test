set script_dir [file normalize [file dirname [info script]]]
set part xc7a35ticsg324-1L
file mkdir $script_dir/build
create_project -force migprobe $script_dir/build -part $part
create_ip -name mig_7series -vendor xilinx.com -module_name ddr3_mig
set_property -dict [list \
    CONFIG.XML_INPUT_FILE [file normalize "$script_dir/mig_a7_35t.prj"] \
] [get_ips ddr3_mig]
set ipdir [get_property IP_DIR [get_ips ddr3_mig]]
puts "IPDIR=$ipdir"
generate_target all [get_ips ddr3_mig]
puts "PRJFILES: [glob -nocomplain -directory $ipdir -types f *.prj]"
puts "TOPFILES: [glob -nocomplain -directory $ipdir -types f *.v *.xci]"
