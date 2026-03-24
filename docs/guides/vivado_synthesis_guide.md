# Vivado Synthesis Guide - Stability QNN

**Document Version**: 1.0
**Last Updated**: 2026-02-02
**Target Tool**: Xilinx Vivado 2025.1

## Table of Contents
1. [Overview](#overview)
2. [Prerequisites](#prerequisites)
3. [Quick Start](#quick-start)
4. [Linting Workflow](#linting-workflow)
5. [Synthesis Workflow](#synthesis-workflow)
6. [Understanding Reports](#understanding-reports)
7. [Troubleshooting](#troubleshooting)

---

## Overview

This guide covers the Vivado synthesis flow for the Stability QNN FPGA implementation. The workflow includes:
1. **Linting**: VHDL coding standards and best practices check
2. **Synthesis**: Logic synthesis and resource mapping
3. **Analysis**: Resource utilization and timing analysis

### Tools Used
- **Vivado Design Suite**: Version 2025.1
- **Target FPGAs**: Artix-7, Zynq-7000, Kintex-7

---

## Prerequisites

### Software Requirements
- Vivado Design Suite 2025.1 or later
- Linux operating system
- 8+ GB RAM
- 20+ GB disk space

### Installation Check
```bash
# Check if Vivado is installed
which vivado

# Check version
vivado -version
```

Expected output:
```
vivado v2025.1 (64-bit)
```

### Setup Environment
```bash
# Source Vivado settings (if not already in PATH)
source /path/to/Vivado/2025.1/settings64.sh

# Verify
vivado -version
```

---

## Quick Start

### Option 1: Run All Checks (Recommended)
```bash
cd /home/arunupscee/Desktop/xtortion/stability_qnn
./scripts/build/run_all_checks.sh
```

This script runs:
1. GHDL compilation (fast syntax check)
2. Vivado linting (comprehensive checks)
3. Vivado synthesis (full synthesis)

### Option 2: Individual Steps

#### Step 1: Linting Only
```bash
./scripts/build/run_vivado_lint.sh
```

#### Step 2: Synthesis (after linting passes)
```bash
./scripts/build/run_vivado_synthesis.sh
```

### Option 3: Custom Target FPGA
```bash
# For Zynq-7020
./scripts/build/run_vivado_synthesis.sh xc7z020clg484-1

# For Kintex-7
./scripts/build/run_vivado_synthesis.sh xc7k70tfbg484-1
```

---

## Linting Workflow

### What is Linting?

Linting checks VHDL code for:
- Syntax errors
- Coding standards violations
- Best practices
- Potential synthesis issues
- Clock domain crossing (CDC) issues
- Unintentional latches
- Combinational loops

### Running Linting

```bash
./scripts/build/run_vivado_lint.sh
```

### Linting Checks Performed

| Check | Description | Pass Criteria |
|-------|-------------|---------------|
| **Syntax** | VHDL syntax validation | No syntax errors |
| **Elaboration** | Design hierarchy check | Elaboration successful |
| **DRC** | Design rule checks | No DRC violations |
| **Methodology** | Coding best practices | No critical warnings |
| **CDC** | Clock domain crossing | Single clock domain OK |
| **Latches** | Unintended latch detection | No latches found |
| **Comb. Loops** | Combinational loops | No loops detected |

### Interpreting Linting Results

#### Success Output
```
========================================
  ✓ LINTING PASSED
========================================

All checks passed successfully!
```

#### Failure Output
```
========================================
  ✗ LINTING FAILED
========================================

Some checks failed. Review reports in:
  build/reports/vivado/
```

### Linting Reports

Located in: `build/reports/vivado/`

| Report | Contents |
|--------|----------|
| `lint_summary.txt` | Overall pass/fail summary |
| `lint_drc.rpt` | Design rule violations |
| `lint_methodology.rpt` | Coding standards issues |
| `lint_hierarchy.rpt` | Design hierarchy |
| `lint_latches.rpt` | Latch detection details |

### Common Linting Issues

#### Issue 1: Syntax Errors
**Symptom**: Linting fails at syntax check

**Solution**: Run GHDL first to catch basic syntax errors
```bash
./scripts/build/compile_all.sh
```

#### Issue 2: Latches Detected
**Symptom**: "Latches detected" warning

**Cause**: Incomplete if/case statements

**Solution**: Ensure all signals assigned in all branches

#### Issue 3: Combinational Loops
**Symptom**: "Combinational loop detected"

**Cause**: Output depends on itself without registers

**Solution**: Add pipeline registers to break loops

---

## Synthesis Workflow

### What is Synthesis?

Synthesis translates RTL code into:
- FPGA primitives (LUTs, FFs, DSPs, BRAMs)
- Resource utilization estimates
- Timing estimates

### Running Synthesis

```bash
./scripts/build/run_vivado_synthesis.sh
```

### Synthesis Process

```
Source Files → Elaboration → Generic Mapping →
Technology Mapping → Optimization → Netlist
```

**Duration**: 5-15 minutes (depending on design size and CPU)

### Synthesis Reports

Located in: `build/reports/vivado/`

| Report | Contents |
|--------|----------|
| `utilization.rpt` | Resource usage summary |
| `utilization_hierarchical.rpt` | Per-module resource breakdown |
| `timing_summary.rpt` | Timing estimates |
| `power.rpt` | Power estimates |
| `drc.rpt` | Design rule checks |
| `methodology.rpt` | Synthesis methodology issues |

### Checkpoint

- **File**: `build/reports/vivado/post_synth.dcp`
- **Purpose**: Vivado checkpoint for incremental flows
- **Usage**: Can open in Vivado GUI for analysis

---

## Understanding Reports

### Resource Utilization Report

**File**: `build/reports/vivado/utilization.rpt`

#### Key Sections

##### 1. Slice Logic
```
+----------------------------+------+-------+
| Site Type                  | Used | Avail |
+----------------------------+------+-------+
| Slice LUTs                 | 5234 | 20800 |
| Slice Registers            | 3456 | 41600 |
| F7 Muxes                   |   45 | 16300 |
| F8 Muxes                   |    8 |  8150 |
+----------------------------+------+-------+
```

**Analysis**:
- LUTs: Combinational logic resources
- Registers: Flip-flops for sequential logic
- Target: <80% utilization for good place & route

##### 2. DSPs
```
+----------------+------+-------+
| Site Type      | Used | Avail |
+----------------+------+-------+
| DSPs           |   96 |   240 |
+----------------+------+-------+
```

**Analysis**:
- Used for multiplication in MAC units
- Expected: ~96-128 DSPs (64 Layer1 + 32 Layer2 + 1 Layer3)

##### 3. Memory
```
+-------------------+------+-------+
| Site Type         | Used | Avail |
+-------------------+------+-------+
| Block RAM Tile    |    3 |    50 |
| RAMB36/FIFO       |    3 |    50 |
| RAMB18            |    0 |   100 |
+-------------------+------+-------+
```

**Analysis**:
- Used for weight storage and buffers
- Expected: 2-4 BRAMs (weight memory)

#### Example Utilization Summary
```
For Artix-7 XC7A35T:
  LUTs:      5,234 / 20,800 (25%)  ✓ Good
  Registers: 3,456 / 41,600 (8%)   ✓ Good
  DSPs:         96 /   240 (40%)   ✓ Good
  BRAMs:         3 /    50 (6%)    ✓ Good
```

### Timing Summary Report

**File**: `build/reports/vivado/timing_summary.rpt`

#### Key Metrics

##### Worst Negative Slack (WNS)
```
WNS (ns): 2.345
```
- **Positive**: Timing met (good!)
- **Negative**: Timing violation (needs fixing)

##### Total Negative Slack (TNS)
```
TNS (ns): 0.000
```
- Sum of all negative slacks
- **0.000**: All paths meet timing

##### Number of Failing Endpoints
```
Failing Endpoints: 0
```
- Paths that don't meet timing
- **0**: All paths pass

#### Maximum Frequency Estimate
```
Max Frequency: 125 MHz (8.0 ns period)
```
- Estimated maximum clock frequency
- Conservative estimate

### Power Report

**File**: `build/reports/vivado/power.rpt`

```
+-------------------------+-------+
| Total On-Chip Power (W) | 0.428 |
| Dynamic (W)             | 0.312 |
| Static (W)              | 0.116 |
+-------------------------+-------+
```

**Analysis**:
- Dynamic: Power from switching activity
- Static: Leakage power
- Expected: <1W for Artix-7 implementation

---

## Troubleshooting

### Issue 1: Synthesis Fails - File Not Found

**Error**:
```
ERROR: [Vivado 12-172] File or Directory 'xxx.vhd' does not exist
```

**Solution**:
- Check file paths in TCL script
- Ensure all files are in expected locations
- Run from project root directory

### Issue 2: Timing Not Met

**Error**:
```
WNS (ns): -1.234 (VIOLATED)
```

**Solutions**:
1. Lower target clock frequency
2. Add pipeline registers
3. Use different synthesis strategy
4. Optimize critical paths

**Try Different Strategy**:
```tcl
# In vivado_synthesize.tcl, change:
set_property strategy Flow_PerfOptimized_high [get_runs synth_1]
```

### Issue 3: Resource Overflow

**Error**:
```
ERROR: [Place 30-58] Design requires more LUTs than available
```

**Solutions**:
1. Target larger FPGA
2. Reduce parallelism
3. Share resources (time-multiplex)
4. Optimize logic

### Issue 4: Multiple Clocks Detected

**Warning**:
```
WARNING: Multiple clocks found
```

**Analysis**:
- Design should have single clock domain
- Check for unintended clock signals
- Review clock generation logic

**Solution**:
- Ensure single clock input
- Remove duplicate clocks
- Add clock constraints

### Issue 5: Latch Inference

**Warning**:
```
WARNING: Latch inferred for signal 'xxx'
```

**Cause**:
- Incomplete assignments in processes
- Missing else clause

**Solution**:
```vhdl
-- BAD (infers latch)
process(clk)
begin
    if condition then
        signal_x <= value;
    end if;
    -- Missing else: signal_x holds previous value
end process;

-- GOOD (no latch)
process(clk)
begin
    if condition then
        signal_x <= value;
    else
        signal_x <= default_value;  -- Always assigned
    end if;
end process;
```

---

## Advanced Topics

### Custom Synthesis Strategies

Edit `scripts/build/vivado_synthesize.tcl`:

```tcl
# Performance-focused
set_property strategy Flow_PerfOptimized_high [get_runs synth_1]

# Area-focused
set_property strategy Flow_AreaOptimized_high [get_runs synth_1]

# Balanced (default)
set_property strategy Vivado Synthesis Defaults [get_runs synth_1]
```

### Adding Timing Constraints

Create `constraints/timing.xdc`:
```tcl
# Clock constraint
create_clock -period 10.000 -name clk [get_ports clk]

# Input/output delays
set_input_delay -clock clk 2.0 [get_ports i_*]
set_output_delay -clock clk 2.0 [get_ports o_*]
```

Add to TCL script:
```tcl
add_files -fileset constrs_1 constraints/timing.xdc
```

### Running in GUI Mode

```bash
# Open Vivado GUI
vivado &

# In Tcl console:
source scripts/build/vivado_synthesize.tcl

# Or open generated project:
# File → Open Project → build/vivado/stability_qnn.xpr
```

---

## Summary Checklist

### Before Synthesis
- [ ] All VHDL files compile with GHDL
- [ ] Linting passes with no critical errors
- [ ] Target FPGA selected correctly

### After Synthesis
- [ ] Resource utilization <80%
- [ ] Timing met (WNS > 0)
- [ ] No critical warnings
- [ ] Power consumption acceptable

### Ready for Next Steps
- [ ] Review all reports
- [ ] Document any issues
- [ ] Proceed to Place & Route (optional)

---

## Next Steps

1. **If Synthesis Passes**:
   - Review resource utilization
   - Check timing estimates
   - Proceed to place & route (optional)
   - Generate bitstream (for hardware testing)

2. **If Synthesis Fails**:
   - Check error messages
   - Review failing module reports
   - Fix issues and re-run

3. **Optimization**:
   - Analyze critical paths
   - Add pipeline stages if needed
   - Try different synthesis strategies

---

## References

- [Vivado Design Suite User Guide](https://www.xilinx.com/support/documentation/sw_manuals/xilinx2025_1/ug910-vivado-getting-started.pdf)
- [Vivado Synthesis Guide](https://www.xilinx.com/support/documentation/sw_manuals/xilinx2025_1/ug901-vivado-synthesis.pdf)
- [README.md](../../README.md)
- [system_overview.md](../architecture/system_overview.md)

---

**Document Status**: Complete
**Last Review**: 2026-02-02
