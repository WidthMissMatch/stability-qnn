# Quick Start Guide - Stability QNN

Get up and running with the Stability QNN FPGA implementation in 5 minutes.

## Prerequisites Check

### Required
- **GHDL** (VHDL simulator): `ghdl --version`
- **Bash**: Available on Linux/macOS

### Optional
- **GTKWave** (waveform viewer): `gtkwave --version`
- **Python 3.7+**: For golden model and tools

## Installation

### Install GHDL (Ubuntu/Debian)
```bash
sudo apt-get update
sudo apt-get install ghdl gtkwave
```

### Install GHDL (macOS)
```bash
brew install ghdl gtkwave
```

### Install GHDL (Other)
See: https://github.com/ghdl/ghdl

## 5-Minute Walkthrough

### Step 1: Navigate to Project (30 seconds)
```bash
cd /home/arunupscee/Desktop/xtortion/stability_qnn
```

### Step 2: Compile RTL (1 minute)
```bash
./scripts/build/compile_all.sh
```

**Expected Output:**
```
========================================
  Stability QNN - RTL Syntax Check
========================================

Phase 1: Packages
✓ fixed_point_pkg.vhd compiled successfully

Phase 2: Weight Package
✓ weights_Q4_11.vhd compiled successfully

Phase 3: Primitives
✓ activation_relu.vhd compiled successfully
✓ activation_sigmoid.vhd compiled successfully

...

========================================
  ✓ All RTL files compiled successfully
========================================
```

If successful, your RTL is syntactically correct!

### Step 3: Explore Project Structure (1 minute)
```bash
# View organized RTL files
tree rtl/

# View verification plans
cat verification/system/README.md
```

### Step 4: Test Python Golden Model (2 minutes)
```bash
cd tools
python golden_model.py
```

This runs the software reference implementation to verify the model logic.

### Step 5: Clean Build (30 seconds)
```bash
cd ..
./scripts/utils/clean_build.sh
```

## Next Steps

### Develop Testbenches
Create testbenches in `verification/` following the plans in README.md files:

1. **System-level** (`verification/system/tb_qnn_top_fast.vhd`)
   - End-to-end testing
   - Dataset integration
   - Highest priority

2. **Integration-level** (`verification/integration/`)
   - Layer engine tests
   - Controller FSM tests

3. **Unit-level** (`verification/unit/`)
   - Component tests
   - Activation functions
   - Buffers

### Run Testbench (When Created)
```bash
./scripts/build/compile_and_run.sh system tb_qnn_top_fast
```

### View Waveforms
```bash
gtkwave build/waveforms/tb_qnn_top_fast.vcd
```

## Common Commands Reference

| Task | Command |
|------|---------|
| Compile RTL | `./scripts/build/compile_all.sh` |
| Run testbench | `./scripts/build/compile_and_run.sh <level> <testbench>` |
| Clean build | `./scripts/utils/clean_build.sh` |
| View waveforms | `gtkwave build/waveforms/<testbench>.vcd` |
| Golden model | `cd tools && python golden_model.py` |
| Dataset test | `cd tools && python test_on_dataset.py` |

## Testbench Levels

| Level | Directory | Purpose |
|-------|-----------|---------|
| `unit` | `verification/unit/` | Individual components |
| `integration` | `verification/integration/` | Layer engines + controller |
| `system` | `verification/system/` | Full QNN end-to-end |

## Directory Structure Quick Reference

```
stability_qnn/
├── rtl/                  # RTL source (11 VHDL files)
├── verification/         # Testbenches (to be developed)
├── data/weights/         # Weight package (2,945 params)
├── tools/                # Python utilities (3 files)
├── scripts/              # Build automation (3 scripts)
├── build/                # Generated artifacts
└── docs/                 # Detailed documentation
```

## Troubleshooting

### GHDL Not Found
```bash
# Install GHDL
sudo apt-get install ghdl
# or
brew install ghdl
```

### Permission Denied on Scripts
```bash
chmod +x scripts/build/*.sh scripts/utils/*.sh
```

### Compilation Errors
- Check GHDL version: `ghdl --version` (need ≥1.0)
- Use VHDL-2008: Scripts use `--std=08` flag
- Check file paths: Ensure you're in project root

### Python Import Errors
```bash
# Install NumPy
pip install numpy
```

## Getting Help

- **Documentation**: See `docs/` directory
- **Architecture**: `docs/architecture/system_overview.md`
- **Simulation Guide**: `docs/guides/simulation_guide.md`
- **Project Status**: `PROJECT_STATUS.md`

## Performance Expectations

| Metric | Value |
|--------|-------|
| RTL Compilation Time | ~10-15 seconds |
| Simulation (100 cycles) | <1 second |
| Full Inference | ~110-120 cycles |
| Testbench Runtime | 1-5 seconds (depends on test) |

## What You Can Do Now

- ✅ **Compile RTL**: Verify syntax correctness
- ✅ **Explore Code**: Understand architecture
- ✅ **Read Docs**: Learn implementation details
- ✅ **Run Golden Model**: Test software reference
- 🔨 **Develop Testbenches**: Create verification tests
- 🔨 **Run Simulations**: Validate hardware behavior
- 🔨 **Synthesize**: Target FPGA (future)

## Sample Workflow

```bash
# 1. Make changes to RTL
vim rtl/layers/layer_engine_64_12_parallel.vhd

# 2. Quick syntax check
./scripts/build/compile_all.sh

# 3. Develop testbench
vim verification/integration/tb_layer_engine_64_12.vhd

# 4. Run simulation
./scripts/build/compile_and_run.sh integration tb_layer_engine_64_12

# 5. View waveforms
gtkwave build/waveforms/tb_layer_engine_64_12.vcd

# 6. Clean up
./scripts/utils/clean_build.sh
```

## Success Criteria

You're ready to proceed if:
- ✅ `compile_all.sh` runs without errors
- ✅ All 11 RTL files compile successfully
- ✅ Build directory created with work files
- ✅ Scripts are executable
- ✅ Project structure matches documentation

---

**Next**: Read [docs/guides/simulation_guide.md](docs/guides/simulation_guide.md) for comprehensive simulation workflow.

**Questions?** Check [PROJECT_STATUS.md](PROJECT_STATUS.md) or explore `docs/` directory.
