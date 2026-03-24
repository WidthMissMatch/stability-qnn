# Simulation Guide - Stability QNN

**Document Version**: 1.0
**Last Updated**: 2026-02-02
**Target Simulator**: GHDL (open-source VHDL simulator)

## Table of Contents
1. [Prerequisites](#prerequisites)
2. [GHDL Installation](#ghdl-installation)
3. [Compilation Workflow](#compilation-workflow)
4. [Testbench Development](#testbench-development)
5. [Running Simulations](#running-simulations)
6. [Waveform Viewing](#waveform-viewing)
7. [Debugging Tips](#debugging-tips)
8. [Common Issues](#common-issues)

---

## Prerequisites

### Required Tools
- **GHDL**: VHDL simulator (version ≥1.0)
- **Bash**: For build scripts (Linux/macOS/WSL)

### Optional Tools
- **GTKWave**: Waveform viewer
- **Python 3.7+**: For golden model and test vector generation
- **Text Editor**: VS Code, Vim, Emacs, etc.

### System Requirements
- Linux, macOS, or Windows (with WSL)
- 2 GB RAM (minimum)
- 500 MB disk space

---

## GHDL Installation

### Ubuntu/Debian
```bash
sudo apt-get update
sudo apt-get install ghdl gtkwave
```

### Fedora/RHEL
```bash
sudo dnf install ghdl gtkwave
```

### macOS (Homebrew)
```bash
brew install ghdl gtkwave
```

### Windows (WSL)
```bash
# Install WSL first, then:
sudo apt-get install ghdl gtkwave

# For GUI (GTKWave):
# Install VcXsrv or X410, then:
export DISPLAY=:0
```

### From Source
```bash
git clone https://github.com/ghdl/ghdl.git
cd ghdl
./configure --prefix=/usr/local
make
sudo make install
```

### Verify Installation
```bash
ghdl --version
# Expected: GHDL 1.0.0 (or later)

gtkwave --version
# Expected: GTKWave Analyzer v3.x
```

---

## Compilation Workflow

### Directory Structure
```
stability_qnn/
├── rtl/                  # RTL source files
├── verification/         # Testbenches
│   ├── unit/
│   ├── integration/
│   └── system/
├── build/                # Build artifacts
│   ├── work/             # Compiled objects (.cf files)
│   ├── waveforms/        # VCD files
│   └── reports/          # Simulation reports
└── scripts/build/        # Build scripts
```

### Build Process

#### Step 1: Clean Previous Build (Optional)
```bash
./scripts/utils/clean_build.sh
```

#### Step 2: Compile RTL Only
```bash
./scripts/build/compile_all.sh
```

**What it does**:
1. Compiles packages (fixed_point_pkg, weights)
2. Compiles primitives (activation functions)
3. Compiles memory components
4. Compiles layer engines
5. Compiles controller
6. Compiles top-level

**Output**: Compiled objects in `build/work/`

**Use case**: Quick syntax check during development

#### Step 3: Compile with Testbench
```bash
./scripts/build/compile_and_run.sh <level> <testbench>
```

**Parameters**:
- `<level>`: `unit`, `integration`, or `system`
- `<testbench>`: Testbench entity name (without `.vhd`)

**Example**:
```bash
./scripts/build/compile_and_run.sh system tb_qnn_top_fast
```

**What it does**:
1. Runs `compile_all.sh` (RTL compilation)
2. Compiles testbench
3. Elaborates design
4. Runs simulation
5. Generates VCD waveform

**Output**:
- Console log
- `build/waveforms/<testbench>.vcd`

---

## Testbench Development

### Testbench Template

```vhdl
-------------------------------------------------------------------------------
-- Testbench Template for Stability QNN Components
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.fixed_point_pkg.all;

entity tb_component_name is
end entity tb_component_name;

architecture behavior of tb_component_name is
    -- Component declaration
    component component_name is
        port (
            clk    : in  std_logic;
            rst    : in  std_logic;
            -- ... other ports ...
            output : out std_logic_vector(15 downto 0)
        );
    end component;

    -- Testbench signals
    signal clk    : std_logic := '0';
    signal rst    : std_logic := '1';
    signal output : std_logic_vector(15 downto 0);

    -- Clock period
    constant CLK_PERIOD : time := 10 ns;  -- 100 MHz

    -- Test control
    signal sim_done : boolean := false;

begin
    -- Clock generation
    clk_process : process
    begin
        while not sim_done loop
            clk <= '0';
            wait for CLK_PERIOD / 2;
            clk <= '1';
            wait for CLK_PERIOD / 2;
        end loop;
        wait;
    end process;

    -- DUT instantiation
    dut : component_name
        port map (
            clk    => clk,
            rst    => rst,
            output => output
        );

    -- Stimulus process
    stimulus : process
    begin
        -- Reset
        rst <= '1';
        wait for CLK_PERIOD * 5;
        rst <= '0';
        wait for CLK_PERIOD;

        -- Test Case 1: Description
        report "Starting Test Case 1";
        -- ... apply stimulus ...
        wait for CLK_PERIOD * 10;

        -- Test Case 2: Description
        report "Starting Test Case 2";
        -- ... apply stimulus ...
        wait for CLK_PERIOD * 10;

        -- End simulation
        report "All tests completed";
        sim_done <= true;
        wait;
    end process;

    -- Checking process
    checker : process(clk)
    begin
        if rising_edge(clk) and rst = '0' then
            -- Add assertions here
            -- Example:
            -- assert output = expected_value
            --     report "Output mismatch!"
            --     severity error;
        end if;
    end process;

end architecture behavior;
```

### Unit Testbench Example: tb_activation_relu

**File**: `verification/unit/tb_activation_relu.vhd`

```vhdl
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.fixed_point_pkg.all;

entity tb_activation_relu is
end entity;

architecture behavior of tb_activation_relu is
    component activation_relu is
        port (
            clk    : in  std_logic;
            rst    : in  std_logic;
            i_data : in  signed(15 downto 0);
            o_data : out signed(15 downto 0)
        );
    end component;

    signal clk    : std_logic := '0';
    signal rst    : std_logic := '1';
    signal i_data : signed(15 downto 0) := (others => '0');
    signal o_data : signed(15 downto 0);

    constant CLK_PERIOD : time := 10 ns;
    signal sim_done : boolean := false;

begin
    clk <= not clk after CLK_PERIOD / 2 when not sim_done;

    dut : activation_relu
        port map (
            clk    => clk,
            rst    => rst,
            i_data => i_data,
            o_data => o_data
        );

    stimulus : process
    begin
        rst <= '1';
        wait for CLK_PERIOD * 5;
        rst <= '0';
        wait for CLK_PERIOD;

        -- Test 1: Positive input (should pass through)
        report "Test 1: Positive input";
        i_data <= to_signed(2048, 16);  -- 1.0 in Q4.11
        wait for CLK_PERIOD;
        assert o_data = to_signed(2048, 16)
            report "Positive input failed"
            severity error;

        -- Test 2: Negative input (should clamp to zero)
        report "Test 2: Negative input";
        i_data <= to_signed(-2048, 16);  -- -1.0 in Q4.11
        wait for CLK_PERIOD;
        assert o_data = to_signed(0, 16)
            report "Negative input failed"
            severity error;

        -- Test 3: Zero input (should remain zero)
        report "Test 3: Zero input";
        i_data <= to_signed(0, 16);
        wait for CLK_PERIOD;
        assert o_data = to_signed(0, 16)
            report "Zero input failed"
            severity error;

        report "All tests passed!";
        sim_done <= true;
        wait;
    end process;

end architecture;
```

### System Testbench Outline: tb_qnn_top_fast

**File**: `verification/system/tb_qnn_top_fast.vhd`

**Structure**:
1. **Setup**: Instantiate DUT, generate clock
2. **Reset**: Apply reset sequence
3. **Test Case 1**: Single inference with known input
   - Load 12 inputs
   - Assert `i_start`
   - Wait for `o_done`
   - Check output against golden model
4. **Test Case 2**: Multiple inferences
   - Loop through dataset samples
   - Verify each output
   - Track accuracy
5. **Test Case 3**: Edge cases
   - All zeros
   - Max values
   - Min values
6. **Report Results**: Print pass/fail summary

---

## Running Simulations

### Quick Simulation (RTL Only)
```bash
./scripts/build/compile_all.sh
```

**Use**: Verify syntax, no functional testing

### Full Simulation (With Testbench)
```bash
./scripts/build/compile_and_run.sh system tb_qnn_top_fast
```

**Use**: Functional verification with waveform

### Manual Simulation (Advanced)

#### Compile RTL
```bash
cd /home/arunupscee/Desktop/xtortion/stability_qnn

ghdl -a --std=08 --workdir=build/work --work=work rtl/packages/fixed_point_pkg.vhd
ghdl -a --std=08 --workdir=build/work --work=work data/weights/weights_Q4_11.vhd
# ... compile other files in dependency order ...
```

#### Compile Testbench
```bash
ghdl -a --std=08 --workdir=build/work --work=work verification/system/tb_qnn_top_fast.vhd
```

#### Elaborate
```bash
ghdl -e --std=08 --workdir=build/work --work=work tb_qnn_top_fast
```

#### Run Simulation
```bash
ghdl -r --std=08 --workdir=build/work --work=work tb_qnn_top_fast \
    --vcd=build/waveforms/tb_qnn_top_fast.vcd \
    --stop-time=10ms
```

#### View Waveform
```bash
gtkwave build/waveforms/tb_qnn_top_fast.vcd
```

---

## Waveform Viewing

### GTKWave Basics

#### Open Waveform
```bash
gtkwave build/waveforms/tb_qnn_top_fast.vcd
```

#### Interface Layout
```
┌──────────────────────────────────────────────────┐
│ Menu Bar: File, Edit, Search, View, Help        │
├──────────┬───────────────────────────────────────┤
│          │                                       │
│ Signal   │    Waveform Display                   │
│ Tree     │    (time vs. signal values)           │
│ (SST)    │                                       │
│          │                                       │
├──────────┴───────────────────────────────────────┤
│ Signal List (selected signals)                   │
└──────────────────────────────────────────────────┘
```

#### Add Signals
1. Navigate signal tree in left pane
2. Select signal(s)
3. Right-click → "Insert" or press `Insert` key
4. Signals appear in waveform display

#### Useful Commands
| Action | Shortcut | Description |
|--------|----------|-------------|
| Zoom In | `Ctrl + Mouse Wheel Up` | Zoom time axis in |
| Zoom Out | `Ctrl + Mouse Wheel Down` | Zoom time axis out |
| Zoom Fit | `Alt + F` | Fit all time to window |
| Search | `Ctrl + F` | Search for signal |
| Marker | `M` | Add marker at cursor |
| Measure | `T` | Time between markers |

### Recommended Signal Groups

#### Top-Level Monitoring
- `clk`, `rst`
- `i_start`, `o_done`, `o_ready`
- `i_input` (expand to see all 12 inputs)
- `o_output`, `o_valid`

#### FSM State
- `controller/state` (current FSM state)
- `controller/layer_enable`

#### Layer 1
- `layer1/mac_sum` (accumulator)
- `layer1/activation_out`
- `buffer64/write_enable`

#### Layer 2
- `layer2/mac_sum`
- `layer2/activation_out`
- `buffer32/write_enable`

#### Layer 3
- `layer3/mac_sum`
- `layer3/sigmoid_out`
- `layer3/output_valid`

### GTKWave Save File
Save signal configuration:
1. File → Write Save File
2. Load later: `gtkwave -a config.gtkw waveform.vcd`

---

## Debugging Tips

### 1. Assertion Failures
**Symptom**: `Error: Assertion violation`

**Debug**:
- Check testbench assertions
- Verify expected vs. actual values
- Add `report` statements with signal values

**Example**:
```vhdl
assert output = expected
    report "Mismatch: got " & integer'image(to_integer(signed(output))) &
           " expected " & integer'image(to_integer(signed(expected)))
    severity error;
```

### 2. Timing Issues
**Symptom**: Signals not updating when expected

**Debug**:
- Check clock generation (is it running?)
- Verify reset sequence (active high or low?)
- Add timing reports: `report "Time: " & time'image(now);`
- View waveform to see timing relationships

### 3. X (Unknown) Values
**Symptom**: Signals show 'X' in waveform

**Causes**:
- Uninitialized signals
- Multiple drivers
- Combinational loops

**Debug**:
- Initialize all signals in testbench
- Check for conflicting assignments
- Use `resolved` types if needed

### 4. Simulation Hangs
**Symptom**: Simulation doesn't complete

**Causes**:
- Infinite loop in testbench
- Clock not running
- Missing `sim_done` flag

**Debug**:
- Add `--stop-time=1ms` to GHDL command
- Check clock generation process
- Add timeout in testbench

### 5. File Not Found Errors
**Symptom**: `cannot open file`

**Debug**:
- Verify file paths (use absolute paths)
- Check current working directory
- Ensure files compiled in correct order

---

## Common Issues

### Issue 1: GHDL Version Mismatch
**Error**: `unknown option --std=08`

**Solution**: Upgrade GHDL to version ≥1.0
```bash
ghdl --version
# If < 1.0, reinstall from package manager or build from source
```

### Issue 2: Work Directory Doesn't Exist
**Error**: `cannot find work directory`

**Solution**:
```bash
mkdir -p build/work
```
Or run:
```bash
./scripts/build/compile_all.sh
```

### Issue 3: Elaboration Fails
**Error**: `entity not found`

**Causes**:
- Component not compiled
- Wrong entity name
- Work library issue

**Solution**:
- Recompile all files in order
- Check entity name spelling
- Verify `--workdir` and `--work` flags

### Issue 4: VCD File Not Generated
**Error**: Waveform file missing

**Solution**:
- Check GHDL command includes `--vcd=<file>.vcd`
- Verify `build/waveforms/` directory exists
- Check simulation actually ran (no errors)

### Issue 5: GTKWave Won't Open
**Error**: `cannot open display`

**Solution** (WSL):
```bash
# Install X server (VcXsrv, X410)
export DISPLAY=:0
```

**Solution** (macOS):
```bash
# Install XQuartz first
xhost +
```

---

## Advanced Topics

### Co-Simulation with Python

**Goal**: Compare VHDL output with Python golden model

**Approach**:
1. Export test vectors from Python to file
2. Read vectors in VHDL testbench
3. Compare outputs
4. Report mismatches

**Example** (Python):
```python
import numpy as np
import csv

# Generate test vectors
inputs = np.random.randn(100, 12)
outputs = golden_model(inputs)

# Write to CSV
with open('test_vectors.csv', 'w') as f:
    writer = csv.writer(f)
    for inp, out in zip(inputs, outputs):
        writer.writerow(list(inp) + [out])
```

**Example** (VHDL):
```vhdl
file test_file : text open read_mode is "test_vectors.csv";
variable file_line : line;
variable test_input : real;
variable expected_output : real;

while not endfile(test_file) loop
    readline(test_file, file_line);
    -- Parse CSV line
    -- Apply inputs to DUT
    -- Check outputs
end loop;
```

### Automated Regression Testing

**Script**: `scripts/sim/run_all_tests.sh`

```bash
#!/bin/bash

TESTS=(
    "unit/tb_activation_relu"
    "unit/tb_activation_sigmoid"
    "integration/tb_layer_engine_64_12"
    "system/tb_qnn_top_fast"
)

PASS=0
FAIL=0

for test in "${TESTS[@]}"; do
    level=$(dirname $test)
    name=$(basename $test)

    echo "Running $test..."
    if ./scripts/build/compile_and_run.sh $level $name; then
        echo "✓ PASS: $test"
        ((PASS++))
    else
        echo "✗ FAIL: $test"
        ((FAIL++))
    fi
done

echo ""
echo "Results: $PASS passed, $FAIL failed"
```

---

## Performance Profiling

### Measure Inference Latency

Add to testbench:
```vhdl
variable start_time : time;
variable end_time : time;
variable latency : time;

-- Start inference
start_time := now;
i_start <= '1';
wait for CLK_PERIOD;
i_start <= '0';

-- Wait for done
wait until o_done = '1';
end_time := now;

-- Calculate latency
latency := end_time - start_time;
report "Inference latency: " & time'image(latency);
```

### Count Clock Cycles

```vhdl
variable cycle_count : integer := 0;

-- Start counting
cycle_count := 0;
i_start <= '1';
wait for CLK_PERIOD;
i_start <= '0';

while o_done = '0' loop
    wait for CLK_PERIOD;
    cycle_count := cycle_count + 1;
end loop;

report "Cycles: " & integer'image(cycle_count);
```

---

## Summary Checklist

### Before Simulation
- [ ] GHDL installed and working
- [ ] GTKWave installed (optional)
- [ ] Project structure in place
- [ ] RTL compiles without errors

### During Development
- [ ] Write testbench following template
- [ ] Add clear test cases
- [ ] Include assertions for checking
- [ ] Generate VCD for debugging

### After Simulation
- [ ] All assertions pass
- [ ] Waveforms look correct
- [ ] Results match golden model
- [ ] Document any issues

---

## Resources

### Official Documentation
- GHDL Manual: https://ghdl.github.io/ghdl/
- GTKWave Tutorial: http://gtkwave.sourceforge.net/
- VHDL-2008 Standard: IEEE 1076-2008

### Project Documentation
- [README.md](../../README.md)
- [QUICK_START.md](../../QUICK_START.md)
- [PROJECT_STATUS.md](../../PROJECT_STATUS.md)
- [system_overview.md](../architecture/system_overview.md)

### External Tutorials
- GHDL Quickstart: https://ghdl.github.io/ghdl/quick_start/
- VHDL Testbench Tutorial: Various online resources

---

**Document Status**: Complete
**Last Review**: 2026-02-02
**Next Update**: After testbench development
