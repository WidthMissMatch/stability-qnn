# Stability QNN — FPGA QNN (ZCU106)

> **Binary power grid stability prediction**  
> VHDL on Zynq UltraScale+ ZCU106 — powered by the **32×32 Matrix Engine (1,024 DSPs @ 100 MHz)**

[![Architecture](https://img.shields.io/badge/Architecture-12--64--32--1-blue)]()
[![Fixed-Point](https://img.shields.io/badge/Fixed--Point-Q4.11-green)]()
[![DSPs](https://img.shields.io/badge/32x32_Engine-1024_DSPs-red)]()
[![Clock](https://img.shields.io/badge/Clock-100_MHz-orange)]()
[![Platform](https://img.shields.io/badge/ZCU106-Zynq_UltraScale+-purple)]()

---

## Architecture: 12 → 64 → 32 → 1

```
Input (12 features): τ1–τ4 (reaction times), p1–p4 (nominal power), g1–g4 (price elasticity)
       ↓
  [Layer 1: 12→64 neurons, ReLU, 12×64 = 768 MACs]
       ↓
  [Layer 2: 64→32 neurons, ReLU, 64×32 = 2,048 MACs]
       ↓
  [Layer 3: 32→1 neurons, Sigmoid, 32×1 = 32 MACs]
       ↓
Output: Binary — 0 = Unstable, 1 = Stable
```

### Layer-by-Layer Breakdown

| Layer | Input | Output | Activation | MACs | 32×32 Engine Tiling |
|-------|-------|--------|------------|------|---------------------|
| Layer 1 | 12 | 64 | ReLU | 12×64 = 768 | 2 tiles of 32 (input padded to 32) × 2 tiles (output) |
| Layer 2 | 64 | 32 | ReLU | 64×32 = 2,048 | 2 tiles of 32 (input split) × 1 tile (output) |
| Layer 3 | 32 | 1 | Sigmoid | 32×1 = 32 | 1 tile (single output) |

---

## How the 32×32 Matrix Engine Builds Large Layers

The 32×32 engine performs one 32-input × 32-output matrix-vector multiply per clock cycle
using **1,024 DSP48E2 blocks** in a fully parallel systolic array.
Layers with more than 32 neurons are computed by **tiling** this engine:

```
┌──────────────────────────────────────────────────────────────────────┐
│  Example: Layer 1→128 neurons  (fault-classification-qnn)            │
│                                                                      │
│  6 inputs padded → 32  (zeros fill unused slots)                    │
│  128 outputs split into 4 tiles of 32                               │
│                                                                      │
│  Tile 0: inputs[0:31] × weights[0:31,  0:31 ] → output[ 0:31 ]     │
│  Tile 1: inputs[0:31] × weights[0:31, 32:63 ] → output[32:63 ]     │
│  Tile 2: inputs[0:31] × weights[0:31, 64:95 ] → output[64:95 ]     │
│  Tile 3: inputs[0:31] × weights[0:31, 96:127] → output[96:127]     │
│                                                                      │
│  4 passes × 1 cycle/pass = 4 cycles total for Layer 1               │
└──────────────────────────────────────────────────────────────────────┘

┌──────────────────────────────────────────────────────────────────────┐
│  Example: Layer 128→64 neurons  (fault-classification-qnn)           │
│                                                                      │
│  128 inputs split into 4 tiles of 32 (input dimension)              │
│  64 outputs split into 2 tiles of 32 (output dimension)             │
│  → 4 × 2 = 8 matrix-vector multiply passes                          │
│                                                                      │
│  Pass (in=0, out=0): inputs[ 0:31] × W[ 0:31,  0:31] → partial[0]  │
│  Pass (in=1, out=0): inputs[32:63] × W[32:63,  0:31] → partial[0]  │  ← accumulate
│  Pass (in=2, out=0): inputs[64:95] × W[64:95,  0:31] → partial[0]  │  ← accumulate
│  Pass (in=3, out=0): inputs[96:127]× W[96:127, 0:31] → partial[0]  │  ← final[0:31]
│       ... repeat for out=1 → output[32:63]                          │
│                                                                      │
│  8 passes × 1 cycle/pass = 8 cycles for Layer 2                     │
└──────────────────────────────────────────────────────────────────────┘

┌──────────────────────────────────────────────────────────────────────┐
│  Example: Layer 64→32  (stability-qnn / fault-detection-qnn)        │
│                                                                      │
│  64 inputs → 2 tiles of 32 inputs                                   │
│  32 outputs → 1 tile (fits exactly)                                  │
│                                                                      │
│  Pass 0: inputs[ 0:31] × W[ 0:31, 0:31] → partial_sum              │
│  Pass 1: inputs[32:63] × W[32:63, 0:31] → partial_sum + → output   │
│                                                                      │
│  2 passes = 2 cycles for Layer 2                                     │
└──────────────────────────────────────────────────────────────────────┘
```

### Tiling Formula

```
input_tiles  = ceil(input_neurons  / 32)
output_tiles = ceil(output_neurons / 32)
total_passes = input_tiles × output_tiles
latency      = total_passes cycles  (at 100 MHz)
```

| Layer | Input Tiles | Output Tiles | Passes | Latency |
|-------|-------------|--------------|--------|---------|
| Layer 1 | 1 | 2 | 2 | 2 cycles |
| Layer 2 | 2 | 1 | 2 | 2 cycles |
| Layer 3 | 1 | 1 | 1 | 1 cycles |

---

## 32×32 Matrix Engine — Resource Profile

```
┌────────────────────────────────────────────────────────┐
│         32×32 Systolic MAC Array                       │
│                                                        │
│  Col:  0    1    2   ...  31                           │
│       ┌────┬────┬────┬───┬────┐                       │
│ Row 0 │DSP │DSP │DSP │...│DSP │  w[0,0..31]           │
│       ├────┼────┼────┼───┼────┤                       │
│ Row 1 │DSP │DSP │DSP │...│DSP │  w[1,0..31]           │
│       ├────┼────┼────┼───┼────┤                       │
│  ...  │ ...                   │                       │
│       ├────┼────┼────┼───┼────┤                       │
│ Row 31│DSP │DSP │DSP │...│DSP │  w[31,0..31]          │
│       └────┴────┴────┴───┴────┘                       │
│                                                        │
│  Each DSP: y[row] += x[col] * w[row,col]              │
│  All 1,024 MACs execute in parallel — 1 cycle         │
└────────────────────────────────────────────────────────┘
```

| Parameter | Value |
|-----------|-------|
| Array size | 32 × 32 |
| DSP48E2 blocks | **1,024** |
| Clock | **100 MHz** |
| Throughput | 1,024 MACs / cycle = **102.4 GMAC/s** |
| LUTs (engine only) | 72,316 (31.39%) |
| Flip-Flops (engine only) | 117,830 (25.57%) |
| DSP utilization | 1,024 / 1,728 = **59.26%** |
| Fixed-point | Q4.11 (16-bit weights & activations) |

---

## Common Module Structure (Shared Across All 3 QNN Projects)

All three QNNs share an identical RTL module hierarchy — only the layer sizes differ:

```
rtl/
├── packages/
│   └── fixed_point_pkg.vhd          ← Q4.11 type defs, MAC helpers (SHARED)
│
├── primitives/
│   ├── activation_relu.vhd          ← ReLU: max(0, x) in Q4.11 (SHARED)
│   └── activation_sigmoid.vhd       ← Sigmoid: LUT-based Q4.11 (SHARED)
│
├── layers/
│   ├── sequential/
│   │   ├── layer_engine_A_B.vhd     ← Sequential: 1 DSP, A→B neurons
│   │   └── layer_engine_B_C.vhd     ←   time-multiplexed over all MACs
│   └── parallel/
│       ├── layer_engine_A_B_parallel.vhd  ← Parallel: 1,024 DSPs
│       └── layer_engine_B_C_parallel.vhd  ←   all neurons at once
│
├── memory/
│   ├── qnn_weight_memory.vhd        ← ROM for pre-trained Q4.11 weights
│   ├── fd_qnn_weight_rom.vhd        ← Pre-loaded weight ROM variant
│   ├── inter_layer_buffer_32.vhd    ← 32-element pipeline register
│   └── inter_layer_buffer_64.vhd    ← 64-element pipeline register
│
├── control/
│   └── (FSM controllers per variant)
│
└── top/
    ├── qnn_top.vhd                  ← Sequential top-level
    ├── qnn_top_fast.vhd             ← Parallel top-level (32×32 engine)
    ├── fd_qnn_engine32x32_top.vhd   ← Engine32×32 standalone top
    └── fd_qnn_preloaded_top.vhd     ← Pre-loaded weights variant
```

### Key Module: `layer_engine_A_B.vhd`

This is the core building block — a **pipelined 3-stage MAC** engine:

```
Pipeline (maps directly to DSP48E2 internal registers):

  Stage 0: Read weight[addr] from ROM, read input[addr]
  Stage 1: Register operands          → DSP AREG / BREG
  Stage 2: Multiply (16×16 → 32-bit)  → DSP MREG
  Stage 3: Accumulate (+= product)    → DSP PREG

  Total: 32 clock cycles per 32-input layer (one cycle per MAC)
  Timing closure: WNS = +1.036 ns at 100 MHz ✅
```

### Key Module: `fixed_point_pkg.vhd`

Defines the Q4.11 arithmetic used everywhere:

```vhdl
-- Q4.11: 1 sign + 4 integer + 11 fractional = 16 bits
-- Range:  [-8.0, +7.9995]
-- Resolution: 1/2048 ≈ 0.000488

subtype t_fixed is signed(15 downto 0);

-- After multiply: Q8.22 (32-bit), truncate back to Q4.11
-- result = product(26 downto 11)  -- keep bits [26:11]
```

### Sequential vs Parallel Variants

| Aspect | Sequential (`qnn_top`) | Parallel (`qnn_top_fast`) |
|--------|------------------------|--------------------------|
| DSPs used | **3** (1 per layer) | **1,024** (32×32 array) |
| Neurons computed | 1 per cycle | 32 per cycle |
| Latency (Layer 64→32) | 2,048 cycles | 2 passes = 2 cycles |
| LUTs | ~7–17K | ~72K |
| Flip-Flops | ~9–19K | ~118K |
| Use case | Area-constrained | Latency-critical |

---

## Vivado Implementation Results — Post-Route (ZCU106 xczu7ev-ffvc1156-2-E)

### Sequential Variant (qnn_top)

| Resource | Used | Available | Utilization |
|----------|------|-----------|-------------|
| CLB LUTs | 9,344 | 230,400 | **4.06%** |
| CLB Registers (FF) | 9,485 | 460,800 | **2.06%** |
| DSP48E2 | 3 | 1,728 | **0.17%** |
| Block RAM Tile | 0 | 312 | 0.00% |
| URAM | 0 | 96 | 0.00% |
| **Timing WNS** | **+1.058 ns** | — | ✅ **Met @ 100 MHz** |
| Total On-Chip Power | 0.702 W | — | — |

> Tool: Vivado v2025.1 | Device: xczu7ev-ffvc1156-2-E | Target: 100 MHz (10 ns)

### Parallel Variant — 32×32 Engine
Same engine as fault-detection-qnn: 1,024 DSPs, 72K LUTs, 118K FFs (see engine report).
## Quick Start

```bash
# Compile all RTL (GHDL)
ghdl -a --std=08 rtl/packages/fixed_point_pkg.vhd
ghdl -a --std=08 rtl/primitives/*.vhd
ghdl -a --std=08 rtl/memory/*.vhd
ghdl -a --std=08 rtl/layers/sequential/*.vhd
ghdl -a --std=08 rtl/top/qnn_top.vhd

# Run integration testbench
ghdl -e --std=08 tb_qnn_integration
ghdl -r --std=08 tb_qnn_integration --vcd=wave.vcd

# Vivado synthesis (sequential)
vivado -mode batch -source scripts/vivado/synth_only_parallel.tcl

# Python golden model validation
python3 tools/test_on_dataset.py
```

---

## Related Projects

| Repo | Task | Architecture | Accuracy |
|------|------|--------------|----------|
| [fault-detection-qnn](https://github.com/WidthMissMatch/fault-detection-qnn) | Fault Detection | 6→64→32→1 | **98.60%** |
| [fault-classification-qnn](https://github.com/WidthMissMatch/fault-classification-qnn) | Fault Classification | 6→128→64→6 | Validated |
| [stability-qnn](https://github.com/WidthMissMatch/stability-qnn) | Grid Stability | 12→64→32→1 | Validated |

All three share the same **32×32 Matrix Engine (1,024 DSPs @ 100 MHz)**.

---

## Platform

| Item | Detail |
|------|--------|
| FPGA | Xilinx Zynq UltraScale+ ZCU106 (xczu7ev-ffvc1156-2-E) |
| Tool | Vivado 2025.1 |
| Language | VHDL-2008 |
| Fixed-Point | Q4.11 (16-bit) |
| Clock | **100 MHz** |
| DSP type | DSP48E2 |

## Simulation Waveform

### QNN Sequential Inference (Vivado xsim)
![QNN Waveform](waveforms/qnn_wave.png)
