# System Architecture Overview - Stability QNN

**Document Version**: 1.0
**Last Updated**: 2026-02-02
**Architecture**: 12 → 64 → 32 → 1 (Inference-Only QNN)

## Table of Contents
1. [System Overview](#system-overview)
2. [Architecture Details](#architecture-details)
3. [Component Descriptions](#component-descriptions)
4. [Data Flow](#data-flow)
5. [Timing Analysis](#timing-analysis)
6. [Resource Estimates](#resource-estimates)
7. [Design Decisions](#design-decisions)

---

## System Overview

### Purpose
Hardware accelerator for power grid stability prediction using a pre-trained Quantized Neural Network (QNN). Processes 12 input features and produces a binary classification output (stable/unstable).

### Key Specifications

| Parameter | Value | Notes |
|-----------|-------|-------|
| Architecture | 12 → 64 → 32 → 1 | 3-layer feedforward network |
| Total Parameters | 2,945 | Weights + biases |
| Data Format | Q4.11 fixed-point | 16-bit: 1 sign, 4 int, 11 frac |
| Clock Cycles/Inference | ~110-120 | Pipelined execution |
| Parallelism | Full layer | All neurons computed in parallel |
| Target Accuracy | >99% | On Smart Grid Stability dataset |

### Design Philosophy
- **Inference-Only**: Pre-trained weights, no training capability
- **Fully Parallel**: Maximum throughput, moderate resource usage
- **Fixed-Point**: Hardware-friendly arithmetic
- **Pipelined**: Overlapped computation across layers
- **Resource-Efficient**: Optimized for FPGA deployment

---

## Architecture Details

### Layer Configuration

#### Layer 1: Input → Hidden 1
- **Input Size**: 12 features (tau1-4, p1-4, g1-4)
- **Output Size**: 64 neurons
- **Weights**: 12 × 64 = 768
- **Biases**: 64
- **Total Parameters**: 832
- **Activation**: ReLU
- **Parallelism**: All 64 neurons computed simultaneously

#### Layer 2: Hidden 1 → Hidden 2
- **Input Size**: 64 neurons
- **Output Size**: 32 neurons
- **Weights**: 64 × 32 = 2,048
- **Biases**: 32
- **Total Parameters**: 2,080
- **Activation**: ReLU
- **Parallelism**: All 32 neurons computed simultaneously

#### Layer 3: Hidden 2 → Output
- **Input Size**: 32 neurons
- **Output Size**: 1 neuron
- **Weights**: 32 × 1 = 32
- **Biases**: 1
- **Total Parameters**: 33
- **Activation**: Sigmoid
- **Output**: Single value (0=stable, 1=unstable)

### Total Resource Count
```
Parameters: 832 + 2,080 + 33 = 2,945
Weights:    768 + 2,048 + 32 = 2,848
Biases:     64 + 32 + 1 = 97
```

---

## Component Descriptions

### 1. Top-Level: qnn_top_fast

**File**: `rtl/top/qnn_top_fast.vhd`

**Purpose**: System integration and interface

**Ports**:
```vhdl
entity qnn_top_fast is
    port (
        clk      : in  std_logic;
        rst      : in  std_logic;
        i_start  : in  std_logic;
        o_done   : out std_logic;
        o_ready  : out std_logic;
        i_input  : in  std_logic_vector(191 downto 0);  -- 12 × 16-bit
        o_output : out std_logic_vector(15 downto 0);   -- 1 × 16-bit
        o_valid  : out std_logic
    );
end entity;
```

**Functionality**:
- Interfaces with external system
- Instantiates all sub-components
- Manages handshaking (start/done/ready)
- Routes data between layers

**State**: Combinational interconnect + FSM control

---

### 2. Controller: qnn_controller_fsm

**File**: `rtl/control/qnn_controller_fsm.vhd`

**Purpose**: FSM for layer sequencing

**States**:
```
IDLE    → Wait for i_start
LAYER1  → Compute Layer 1 (12 → 64)
LAYER2  → Compute Layer 2 (64 → 32)
LAYER3  → Compute Layer 3 (32 → 1)
DONE    → Assert o_done, wait for i_start de-assertion
```

**Outputs**:
- Layer enable signals
- Buffer write enables
- Done flag
- Ready flag

**Timing**:
- LAYER1: ~12-15 cycles
- LAYER2: ~64-70 cycles
- LAYER3: ~32-35 cycles
- Total: ~110-120 cycles

---

### 3. Weight Memory: qnn_weight_memory

**File**: `rtl/memory/qnn_weight_memory.vhd`

**Purpose**: Storage and retrieval of 2,945 quantized parameters

**Organization**:
```
Address Range | Content
0-831         | Layer 1 params (768 weights + 64 biases)
832-2911      | Layer 2 params (2048 weights + 32 biases)
2912-2944     | Layer 3 params (32 weights + 1 bias)
```

**Interface**:
- Address input (select parameter)
- Layer select (determine offset)
- Data output (Q4.11 value)

**Implementation**:
- ROM initialized from `data/weights/weights_Q4_11.vhd`
- Single-cycle read access
- Synchronous operation

---

### 4. Layer Engine 1: layer_engine_64_12_parallel

**File**: `rtl/layers/layer_engine_64_12_parallel.vhd`

**Purpose**: Compute Layer 1 (12 → 64 + ReLU)

**Architecture**:
```
For each of 64 output neurons:
    1. Multiply-Accumulate (MAC):
       sum = Σ(input[i] × weight[i]) for i=0..11
    2. Add bias:
       sum = sum + bias
    3. Apply ReLU:
       output = max(0, sum)
```

**Parallelism**: All 64 neurons computed in parallel

**Timing**:
- MAC: 12 cycles (one per input)
- Bias: 1 cycle
- ReLU: 1 cycle (combinational)
- Total: ~12-15 cycles

**Resources**:
- 64 MAC units (64 multipliers, 64 adders)
- 64 ReLU activation units
- 64 accumulator registers

---

### 5. Inter-Layer Buffer 64: inter_layer_buffer_64

**File**: `rtl/memory/inter_layer_buffer_64.vhd`

**Purpose**: Store Layer 1 output (64 neurons)

**Interface**:
- Sequential write (1 value per cycle)
- Parallel read (all 64 values simultaneously)
- Write enable control

**Timing**:
- Write: 64 cycles (one per neuron)
- Read: 1 cycle (parallel access)

---

### 6. Layer Engine 2: layer_engine_32_64_parallel

**File**: `rtl/layers/layer_engine_32_64_parallel.vhd`

**Purpose**: Compute Layer 2 (64 → 32 + ReLU)

**Architecture**: Similar to Layer 1
- 32 neurons computed in parallel
- Each neuron: 64 MACs + bias + ReLU

**Timing**:
- MAC: 64 cycles (one per input)
- Bias: 1 cycle
- ReLU: 1 cycle
- Total: ~64-70 cycles

**Resources**:
- 32 MAC units
- 32 ReLU activation units
- 32 accumulator registers

---

### 7. Inter-Layer Buffer 32: inter_layer_buffer_32

**File**: `rtl/memory/inter_layer_buffer_32.vhd`

**Purpose**: Store Layer 2 output (32 neurons)

**Interface**: Similar to Buffer 64
- Sequential write (32 cycles)
- Parallel read (1 cycle)

---

### 8. Layer Engine 3: layer_engine_1_32_parallel

**File**: `rtl/layers/layer_engine_1_32_parallel.vhd`

**Purpose**: Compute Layer 3 (32 → 1 + Sigmoid)

**Architecture**:
- Single output neuron
- 32 MACs + bias + Sigmoid

**Timing**:
- MAC: 32 cycles (one per input)
- Bias: 1 cycle
- Sigmoid: 1 cycle (lookup table)
- Total: ~32-35 cycles

**Sigmoid Implementation**:
- Lookup table (LUT) for Q4.11 input
- Approximates 1 / (1 + exp(-x))
- Single-cycle combinational

---

### 9. Activation Functions

#### ReLU: activation_relu
**File**: `rtl/primitives/activation_relu.vhd`

**Function**: `f(x) = max(0, x)`

**Implementation**:
```vhdl
if signed(input) < 0 then
    output <= (others => '0');
else
    output <= input;
end if;
```

**Timing**: Combinational (0 cycles)

#### Sigmoid: activation_sigmoid
**File**: `rtl/primitives/activation_sigmoid.vhd`

**Function**: `f(x) = 1 / (1 + exp(-x))`

**Implementation**: Lookup table
- 256 entries for Q4.11 input range [-8, 8)
- Linear interpolation (optional)
- Single-cycle access

**Timing**: Combinational (0 cycles with LUT)

---

### 10. Fixed-Point Package: fixed_point_pkg

**File**: `rtl/packages/fixed_point_pkg.vhd`

**Purpose**: Q4.11 utilities and type definitions

**Contents**:
- Type definitions (`signed(15 downto 0)`)
- Multiplication with truncation
- Addition with saturation
- Conversion functions (integer ↔ Q4.11)
- Constants (max, min, zero)

**Q4.11 Format**:
```
Bit: 15 14 13 12 11 | 10 9 8 7 6 5 4 3 2 1 0
     S  I  I  I  I  |  F F F F F F F F F F F
     Sign  Integer  |       Fractional
```

**Range**: [-8.0, 7.999...]
**Resolution**: 2^-11 ≈ 0.00048828

---

## Data Flow

### Inference Pipeline

```
1. User asserts i_start with i_input (12 features)
   ↓
2. FSM enters LAYER1 state
   ↓
3. Layer Engine 1 computes 64 neurons (12 MACs each)
   - Read weights from weight memory
   - Compute MAC for each neuron
   - Apply ReLU activation
   - Write to Buffer 64
   ↓
4. FSM enters LAYER2 state
   ↓
5. Layer Engine 2 computes 32 neurons (64 MACs each)
   - Read Buffer 64 (parallel)
   - Read weights from weight memory
   - Compute MAC for each neuron
   - Apply ReLU activation
   - Write to Buffer 32
   ↓
6. FSM enters LAYER3 state
   ↓
7. Layer Engine 3 computes 1 neuron (32 MACs)
   - Read Buffer 32 (parallel)
   - Read weights from weight memory
   - Compute MAC
   - Apply Sigmoid activation
   - Output final value
   ↓
8. FSM enters DONE state
   ↓
9. o_done asserted, o_output valid
   ↓
10. User reads output, de-asserts i_start
    ↓
11. FSM returns to IDLE, o_ready asserted
```

### Weight Access Pattern

**Layer 1**:
```
For neuron j (0..63):
    For input i (0..11):
        weight_addr = j * 12 + i
        bias_addr = 768 + j
```

**Layer 2**:
```
For neuron j (0..31):
    For input i (0..63):
        weight_addr = 832 + j * 64 + i
        bias_addr = 832 + 2048 + j
```

**Layer 3**:
```
For input i (0..31):
    weight_addr = 2912 + i
    bias_addr = 2944
```

---

## Timing Analysis

### Cycle-by-Cycle Breakdown

| Cycle | FSM State | Activity |
|-------|-----------|----------|
| 0 | IDLE | Wait for i_start |
| 1 | LAYER1 | Begin Layer 1 MAC |
| 2-12 | LAYER1 | MAC operations (12 inputs) |
| 13 | LAYER1 | Add bias, apply ReLU |
| 14 | LAYER1 | Write to Buffer 64 |
| 15 | LAYER2 | Begin Layer 2 MAC |
| 16-79 | LAYER2 | MAC operations (64 inputs) |
| 80 | LAYER2 | Add bias, apply ReLU |
| 81 | LAYER2 | Write to Buffer 32 |
| 82 | LAYER3 | Begin Layer 3 MAC |
| 83-114 | LAYER3 | MAC operations (32 inputs) |
| 115 | LAYER3 | Add bias, apply Sigmoid |
| 116 | LAYER3 | Output valid |
| 117 | DONE | Assert o_done |
| 118+ | DONE | Wait for i_start de-assertion |

**Total Inference**: ~117 cycles

**Throughput** (at 100 MHz):
- Latency: 1.17 µs per inference
- Throughput: ~854,000 inferences/second

---

## Resource Estimates

### Preliminary (Pre-Synthesis)

#### Logic Resources
| Resource | Estimate | Calculation |
|----------|----------|-------------|
| LUTs | 5,000-8,000 | MAC logic + control |
| FFs | 3,000-5,000 | Pipeline registers + accumulators |
| DSPs | 64-128 | MAC multipliers (64 Layer1 + 32 Layer2 + 1 Layer3) |
| BRAMs | 2-4 | Weight memory (2,945 × 16 bits ≈ 6 kB) |

#### Memory Breakdown
| Component | Size (bits) | BRAMs (est.) |
|-----------|-------------|--------------|
| Weights | 2,848 × 16 = 45,568 | 2-3 |
| Biases | 97 × 16 = 1,552 | <1 |
| Buffer 64 | 64 × 16 = 1,024 | <1 |
| Buffer 32 | 32 × 16 = 512 | <1 |

**Total Memory**: ~48 kbits (6 kB)

### Target FPGA Candidates

#### Xilinx
- **Artix-7 (XC7A35T)**: Sufficient (33k LUTs, 90 DSPs, 50 BRAMs)
- **Zynq-7000 (XC7Z020)**: Comfortable (53k LUTs, 220 DSPs, 140 BRAMs)
- **Kintex-7 (XC7K70T)**: Overkill but fast

#### Intel/Altera
- **Cyclone V (5CEBA4)**: Sufficient (18k LEs, 66 DSPs, 3.1 Mb RAM)
- **Arria 10 (10AS032)**: High-performance option

---

## Design Decisions

### 1. Fixed-Point vs. Floating-Point
**Decision**: Q4.11 fixed-point

**Rationale**:
- Simpler hardware (no FPU required)
- Predictable rounding behavior
- Lower resource usage
- Sufficient precision for neural networks
- Faster arithmetic

**Trade-offs**:
- Limited dynamic range ([-8, 8))
- Manual quantization required
- Potential accuracy loss (mitigated by training)

### 2. Fully Parallel vs. Sequential
**Decision**: Fully parallel layers

**Rationale**:
- Maximum throughput
- Moderate resource usage (still fits on low-end FPGAs)
- Simplified control logic
- Predictable timing

**Trade-offs**:
- Higher resource usage than sequential
- More DSPs required

**Alternative**: Time-multiplexed (1 MAC unit per layer)
- Would save ~90% of DSPs
- Would increase latency by ~100x

### 3. Pipelined vs. Non-Pipelined
**Decision**: Pipelined layer execution

**Rationale**:
- Overlapped computation
- Better throughput
- Still fits resource budget

**Trade-offs**:
- Slightly more complex control
- Requires inter-layer buffers

### 4. Weight Storage: ROM vs. BRAM
**Decision**: BRAM (initialized ROM)

**Rationale**:
- Standard FPGA block RAM
- Simple addressing
- Future: Could support weight updates

**Trade-offs**:
- Uses BRAMs (but minimal)

**Alternative**: LUT-based distributed RAM
- Would save BRAMs but use more LUTs

### 5. Activation Function Implementation
**Decision**: ReLU (comparator), Sigmoid (LUT)

**Rationale**:
- ReLU: Trivial in hardware (just a mux)
- Sigmoid: LUT faster than Taylor series
- Single-cycle latency

**Trade-offs**:
- Sigmoid LUT uses some memory (but <1 BRAM)

---

## Performance Targets

| Metric | Target | Expected |
|--------|--------|----------|
| Latency | <200 cycles | ~117 cycles ✅ |
| Throughput | >500k inferences/s | ~854k ✅ |
| Accuracy | >99% | TBD (verify) |
| Clock Freq | 100 MHz | TBD (synthesis) |
| Power | <500 mW | TBD (analysis) |

---

## Future Enhancements

### Near-Term
- [ ] Add AXI4-Lite interface for SoC integration
- [ ] Support batch processing (multiple inferences)
- [ ] Add performance counters

### Long-Term
- [ ] Support different quantization formats (INT8, INT4)
- [ ] Add weight update capability (for online learning)
- [ ] Multi-clock domain for higher throughput
- [ ] Compressed weight storage

---

## References

### Related Documents
- [README.md](../../README.md) - Project overview
- [QUICK_START.md](../../QUICK_START.md) - Getting started
- [PROJECT_STATUS.md](../../PROJECT_STATUS.md) - Current status
- [simulation_guide.md](../guides/simulation_guide.md) - Simulation workflow

### External References
- Smart Grid Stability Dataset: UCI ML Repository
- VHDL-2008 Standard: IEEE 1076-2008
- Fixed-Point Arithmetic: "Digital Signal Processing" by Proakis & Manolakis

---

**Document Status**: Complete
**Next Update**: After verification and synthesis
