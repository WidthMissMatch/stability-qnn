# Vivado Implementation Script - Sequential Stability QNN on ZCU106
# Target: xczu7ev-ffvc1156-2-e (ZCU106 board)

set proj_dir "/home/arunupscee/Desktop/xtortion/stability_qnn"
set part "xczu7ev-ffvc1156-2-e"
set rpt_dir "$proj_dir/reports"
file mkdir $rpt_dir

# Create in-memory project
create_project -in_memory -part $part

# Add source files (sequential variant)
read_vhdl -vhdl2008 $proj_dir/rtl/packages/fixed_point_pkg.vhd
read_vhdl -vhdl2008 $proj_dir/data/weights/weights_Q4_11.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/primitives/activation_relu.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/primitives/activation_sigmoid.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/memory/qnn_weight_memory.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/memory/inter_layer_buffer_64.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/memory/inter_layer_buffer_32.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/layers/layer_engine_64_12.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/layers/layer_engine_32_64.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/layers/layer_engine_1_32.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/control/qnn_controller_fsm.vhd
read_vhdl -vhdl2008 $proj_dir/rtl/top/qnn_top.vhd

# Set top module
set_property top qnn_top [current_fileset]

# Write constraint file
set xdc_file "$proj_dir/scripts/vivado/qnn_sequential.xdc"
set fp [open $xdc_file w]
puts $fp "create_clock -period 10.000 -name clk \[get_ports clk\]"
puts $fp "set_input_delay -clock clk 2.0 \[get_ports -filter {NAME != clk}\]"
puts $fp "set_output_delay -clock clk 2.0 \[get_ports *\]"
close $fp
read_xdc $xdc_file

# Synthesis
puts "============================================"
puts "  SYNTHESIS - Sequential Stability QNN on ZCU106"
puts "============================================"
synth_design -top qnn_top -part $part
report_utilization -file $rpt_dir/synth_utilization_sequential.rpt

# Implementation
puts "============================================"
puts "  IMPLEMENTATION"
puts "============================================"
opt_design
place_design
route_design

# Generate Reports
puts "============================================"
puts "  GENERATING REPORTS"
puts "============================================"

report_utilization -file $rpt_dir/impl_utilization_sequential.rpt
report_utilization -hierarchical -file $rpt_dir/impl_utilization_hier_sequential.rpt
report_timing_summary -file $rpt_dir/impl_timing_sequential.rpt
report_power -file $rpt_dir/impl_power_sequential.rpt

# Print summary to console
puts ""
puts "========================================================"
puts "  SEQUENTIAL STABILITY QNN - ZCU106 IMPLEMENTATION"
puts "  Architecture: 12 -> 64 -> 32 -> 1"
puts "========================================================"
puts ""
puts [report_utilization -return_string]
puts ""
puts "--- POWER ---"
puts [report_power -return_string]
puts ""
puts "--- TIMING ---"
puts [report_timing_summary -return_string]
puts ""
puts "========================================================"
puts "  DONE"
puts "========================================================"

exit
