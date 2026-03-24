#!/bin/bash
################################################################################
# Compilation Script: compile_system_test.sh
# Description: Compiles all VHDL files for system-level testbench simulation
# Usage: ./compile_system_test.sh
################################################################################

set -e  # Exit on error

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Directories
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build/sim"
RTL_DIR="$PROJECT_ROOT/rtl"
DATA_DIR="$PROJECT_ROOT/data"
VERIF_DIR="$PROJECT_ROOT/verification/system"

# GHDL settings
GHDL_STD="--std=08"
GHDL_WORK="--work=work"
GHDL="ghdl"

echo "========================================"
echo "Stability QNN - System Test Compilation"
echo "========================================"
echo "Project Root: $PROJECT_ROOT"
echo "Build Dir:    $BUILD_DIR"
echo ""

# Create build directory
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

# Function to compile a VHDL file
compile_vhdl() {
    local file=$1
    local desc=$2
    echo -n "Compiling $desc... "
    if $GHDL -a $GHDL_STD $GHDL_WORK "$file" 2>&1 | tee compile.log | grep -i "error"; then
        echo -e "${RED}FAILED${NC}"
        cat compile.log
        exit 1
    else
        echo -e "${GREEN}OK${NC}"
    fi
}

echo "Step 1: Compiling Packages"
echo "----------------------------"
compile_vhdl "$RTL_DIR/packages/fixed_point_pkg.vhd" "Fixed-Point Package"

echo ""
echo "Step 2: Compiling Weight Data"
echo "------------------------------"
compile_vhdl "$DATA_DIR/weights/weights_Q4_11.vhd" "Weight Package (Q4.11)"

echo ""
echo "Step 3: Compiling Test Vectors"
echo "-------------------------------"
if [ ! -f "$VERIF_DIR/stability_dataset_test_vectors_pkg.vhd" ]; then
    echo -e "${RED}ERROR: Test vector package not found!${NC}"
    echo "Please run: cd tools && python3 dataset_to_vhdl.py --samples 100"
    exit 1
fi
compile_vhdl "$VERIF_DIR/stability_dataset_test_vectors_pkg.vhd" "Test Vector Package"

echo ""
echo "Step 4: Compiling Primitives"
echo "-----------------------------"
compile_vhdl "$RTL_DIR/primitives/activation_relu.vhd" "ReLU Activation"
compile_vhdl "$RTL_DIR/primitives/activation_sigmoid.vhd" "Sigmoid Activation"

echo ""
echo "Step 5: Compiling Memory Modules"
echo "---------------------------------"
compile_vhdl "$RTL_DIR/memory/qnn_weight_memory.vhd" "Weight Memory"
compile_vhdl "$RTL_DIR/memory/inter_layer_buffer_32.vhd" "Inter-Layer Buffer 32"
compile_vhdl "$RTL_DIR/memory/inter_layer_buffer_64.vhd" "Inter-Layer Buffer 64"

echo ""
echo "Step 6: Compiling Layer Engines"
echo "--------------------------------"
compile_vhdl "$RTL_DIR/layers/layer_engine_64_12_parallel.vhd" "Layer Engine 64-input/12-feature"
compile_vhdl "$RTL_DIR/layers/layer_engine_32_64_parallel.vhd" "Layer Engine 32→64"
compile_vhdl "$RTL_DIR/layers/layer_engine_1_32_parallel.vhd" "Layer Engine 1-output/32-input"

echo ""
echo "Step 7: Compiling Control Logic"
echo "--------------------------------"
compile_vhdl "$RTL_DIR/control/qnn_controller_fsm.vhd" "Controller FSM"

echo ""
echo "Step 8: Compiling Top-Level"
echo "----------------------------"
compile_vhdl "$RTL_DIR/top/qnn_top_fast.vhd" "Top-Level (qnn_top_fast)"

echo ""
echo "Step 9: Compiling Testbench"
echo "----------------------------"
compile_vhdl "$VERIF_DIR/tb_qnn_top_fast.vhd" "System Testbench"

echo ""
echo "Step 10: Elaborating Design"
echo "----------------------------"
echo -n "Elaborating tb_qnn_top_fast... "
if $GHDL -e $GHDL_STD $GHDL_WORK tb_qnn_top_fast 2>&1 | tee elaborate.log | grep -i "error"; then
    echo -e "${RED}FAILED${NC}"
    cat elaborate.log
    exit 1
else
    echo -e "${GREEN}OK${NC}"
fi

echo ""
echo "========================================"
echo -e "${GREEN}✓ Compilation Successful!${NC}"
echo "========================================"
echo ""
echo "Next steps:"
echo "  1. cd $BUILD_DIR"
echo "  2. ghdl -r $GHDL_STD tb_qnn_top_fast --stop-time=100ms --wave=sim.ghw > sim.log 2>&1"
echo "  3. gtkwave sim.ghw (optional - view waveforms)"
echo "  4. tail -50 sim.log (view results)"
echo ""
