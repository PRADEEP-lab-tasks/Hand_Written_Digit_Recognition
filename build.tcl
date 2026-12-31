# vivado -mode batch -source build.tcl
set root [file dirname [file normalize [info script]]]
create_project digit_fpga $root/build -part xc7a35tcpg236-1 -force
add_files [glob $root/rtl/*.v]
add_files [glob $root/model/*.mem]
add_files $root/model/model_params.vh
set_property file_type "Verilog Header" [get_files model_params.vh]
set_property include_dirs $root/model [current_fileset]
add_files -fileset constrs_1 $root/constraints/basys3_digit.xdc
set_property top top [current_fileset]
update_compile_order -fileset sources_1
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
puts "bitstream: $root/build/digit_fpga.runs/impl_1/top.bit"
