# ==============================================================================
# Vivado Implementation Script - ST QNN Pre-loaded Weights on 32x32 MAC Array
# Target: xczu7ev-ffvc1156-2-e (ZCU106 board)
#
# Uses compute_subsystem_32x32 directly with pre-loaded weights (no serial I/O).
# Weights stored as VHDL constants -> Vivado maps to LUT ROM / registers.
# Expected: 1024 DSP48E2, ~65 cycle inference, 0 BRAM.
# ==============================================================================

set proj_dir "/home/arunupscee/Desktop/xtortion/stability_qnn"
set engine_dir "/home/arunupscee/Desktop/xtortion/matrix_enginee_32x32/src/rtl"
set part "xczu7ev-ffvc1156-2-e"
set rpt_dir "$proj_dir/reports/preloaded"
file mkdir $rpt_dir

# Create in-memory project
create_project -in_memory -part $part

# ==============================================================================
# Source Files - Compute Subsystem Only (12 files from matrix engine)
# ==============================================================================

# MAC units
read_vhdl -vhdl2008 $engine_dir/compute/mac_unit_dsp48e2.vhd
read_vhdl -vhdl2008 $engine_dir/compute/mac_unit_dsp48e2_64bit.vhd
read_vhdl -vhdl2008 $engine_dir/compute/mac_unit_behavioral.vhd

# MAC rows
read_vhdl -vhdl2008 $engine_dir/compute/mac_row.vhd
read_vhdl -vhdl2008 $engine_dir/compute/mac_row_32.vhd

# MAC arrays
read_vhdl -vhdl2008 $engine_dir/compute/mac_array_8x8.vhd
read_vhdl -vhdl2008 $engine_dir/compute/mac_array_32x32.vhd

# Adder trees
read_vhdl -vhdl2008 $engine_dir/compute/adder_tree_8to1.vhd
read_vhdl -vhdl2008 $engine_dir/compute/adder_tree_8to1_dsp.vhd
read_vhdl -vhdl2008 $engine_dir/compute/adder_tree_32to1.vhd

# Post-processing
read_vhdl -vhdl2008 $engine_dir/compute/bias_adder_pipelined.vhd
read_vhdl -vhdl2008 $engine_dir/compute/activation_unit.vhd

# Compute subsystem top
read_vhdl -vhdl2008 $engine_dir/top/compute_subsystem_32x32.vhd

# ==============================================================================
# Source Files - ST QNN Pre-loaded Top (2 files)
# ==============================================================================

# Weight package
read_vhdl -vhdl2008 $proj_dir/data/weights/weights_Q4_11.vhd

# Pre-loaded QNN top
read_vhdl -vhdl2008 $proj_dir/rtl/top/st_qnn_preloaded_top.vhd

# ==============================================================================
# Constraints
# ==============================================================================

read_xdc $proj_dir/scripts/vivado/qnn_sequential.xdc

# Set top module
set_property top st_qnn_preloaded_top [current_fileset]

# ==============================================================================
# Synthesis
# ==============================================================================
puts ""
puts "============================================================"
puts "  SYNTHESIS - ST QNN Pre-loaded Weights (ZCU106)"
puts "============================================================"
puts ""

synth_design -top st_qnn_preloaded_top -part $part -flatten_hierarchy rebuilt

report_utilization -file $rpt_dir/synth_utilization.rpt
report_utilization -hierarchical -file $rpt_dir/synth_utilization_hier.rpt

puts ""
puts "--- SYNTHESIS UTILIZATION ---"
puts [report_utilization -return_string]
puts ""

# ==============================================================================
# Implementation (Opt -> Place -> Route)
# ==============================================================================
puts ""
puts "============================================================"
puts "  IMPLEMENTATION (opt -> place -> route)"
puts "============================================================"
puts ""

# Waive DSP48E2 OPMODE DRC
set_property IS_ENABLED FALSE [get_drc_checks REQP-2107]

opt_design
place_design
route_design

# ==============================================================================
# Generate Reports
# ==============================================================================
puts ""
puts "============================================================"
puts "  GENERATING REPORTS"
puts "============================================================"
puts ""

report_utilization -file $rpt_dir/impl_utilization.rpt
report_utilization -hierarchical -file $rpt_dir/impl_utilization_hier.rpt
report_timing_summary -file $rpt_dir/impl_timing.rpt
report_power -file $rpt_dir/impl_power.rpt

# ==============================================================================
# Print Summary to Console
# ==============================================================================
puts ""
puts "================================================================"
puts "  ST QNN PRE-LOADED WEIGHTS - ZCU106 IMPLEMENTATION COMPLETE"
puts "================================================================"
puts ""
puts "--- UTILIZATION ---"
puts [report_utilization -return_string]
puts ""
puts "--- POWER ---"
puts [report_power -return_string]
puts ""
puts "--- TIMING ---"
puts [report_timing_summary -return_string]
puts ""
puts "================================================================"
puts "  Reports saved to: $rpt_dir/"
puts "================================================================"
puts ""

exit
