set part xc7a100tcsg324-1
create_project -force probe build/probe -part $part
add_files -fileset sources_1 probe_n4ddr.sv
add_files -fileset constrs_1 probe.xdc
set_property top probe_n4ddr [current_fileset]
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} { puts "SYNTH FAILED"; exit 1 }
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { puts "IMPL FAILED"; exit 1 }
puts "PROBE BUILD DONE"
