set proj_dir "/home/arunupscee/Desktop/xtortion/stability_qnn"
set part "xczu7ev-ffvc1156-2-e"
set rpt_dir "$proj_dir/reports"
file mkdir $rpt_dir

create_project -in_memory -part $part

read_vhdl -vhdl2008 $proj_dir/rtl/packages/fixed_point_pkg.vhd
read_vhdl -vhdl2008 $proj_dir/data/weights/weights_Q4_11.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/primitives/activation_relu.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/primitives/activation_sigmoid.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/memory/qnn_weight_memory.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/memory/inter_layer_buffer_64.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/memory/inter_layer_buffer_32.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/layers/layer_engine_64_12_parallel.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/layers/layer_engine_32_64_parallel.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/layers/layer_engine_1_32_parallel.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/control/qnn_controller_fsm.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/top/qnn_top_fast.vhd

set_property top qnn_top_fast [current_fileset]

synth_design -top qnn_top_fast -part $part -no_timing_driven

report_utilization -file $rpt_dir/synth_utilization_parallel.rpt
puts [report_utilization -return_string]

exit
