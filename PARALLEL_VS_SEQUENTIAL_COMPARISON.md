# QNN Architecture Comparison: Parallel vs Sequential

**Target FPGA:** Xilinx ZCU106 (xczu7ev-ffvc1156-2-e)
**Neural Network:** 12 -> 64 -> 32 -> 1 (Q4.11 fixed-point, stability assessment QNN)
**Tool:** Vivado 2025.1
**Clock:** 100 MHz (10 ns period)

---

## Resource Utilization Summary

| Resource        | Sequential (`qnn_top`) | Parallel (`qnn_top_fast`) (est.) | ZCU106 Available | Seq. Util% | Par. Util%    |
|-----------------|----------------------:|--------------------------------:|-----------------:|----------:|-------------:|
| CLB LUTs        |                 9,344 |                          ~2,820 |          230,400 |     4.06% |       ~1.22% |
| Flip-Flops      |                 9,485 |                          ~3,593 |          460,800 |     2.06% |       ~0.78% |
| DSP48E2         |                     3 |                           2,848 |            1,728 |     0.17% |      164.81% |
| Block RAM       |                     0 |                               0 |              312 |     0.00% |        0.00% |
| URAM            |                     0 |                               0 |               96 |     0.00% |        0.00% |
| Bonded I/O      |                   214 |                             214 |              360 |    59.44% |       59.44% |

> **Sequential** numbers are from Vivado post-implementation (routed). **Parallel** numbers are **estimated** by scaling from the Fault Detection QNN's actual parallel data using the MAC ratio (2,848/2,464 = 1.16x). The parallel design requires 2,848 DSPs (164.8% of ZCU106), so it **cannot be implemented** on this device.

---

## DSP Breakdown by Layer

### Sequential (1 DSP per layer = time-shared MAC)

| Layer | Operation | Neurons | Inputs | MACs | DSPs Used | Strategy |
|-------|-----------|---------|--------|------|-----------|----------|
| Layer 1 | 12 -> 64 (ReLU) | 64 | 12 | 768 | **1** | Sequential MAC over 768 cycles |
| Layer 2 | 64 -> 32 (ReLU) | 32 | 64 | 2,048 | **1** | Sequential MAC over 2,048 cycles |
| Layer 3 | 32 -> 1 (Sigmoid) | 1 | 32 | 32 | **1** | Sequential MAC over 32 cycles |
| **Total** | | **97** | | **2,848** | **3** | |

### Parallel (1 DSP per MAC operation = all MACs in parallel)

| Layer | Operation | Neurons | Inputs | MACs | DSPs Needed | Strategy |
|-------|-----------|---------|--------|------|-------------|----------|
| Layer 1 | 12 -> 64 (ReLU) | 64 | 12 | 768 | **768** | All 64 neurons x 12 inputs simultaneously |
| Layer 2 | 64 -> 32 (ReLU) | 32 | 64 | 2,048 | **2,048** | All 32 neurons x 64 inputs simultaneously |
| Layer 3 | 32 -> 1 (Sigmoid) | 1 | 32 | 32 | **32** | Single neuron x 32 inputs simultaneously |
| **Total** | | **97** | | **2,848** | **2,848** | |

> The parallel design requires 2,848 multipliers, exceeding the ZCU106's 1,728 DSP48E2 slices by 1,120. This design cannot be implemented on ZCU106 and would require a larger FPGA (e.g., Virtex UltraScale+ VU9P with 6,840 DSPs).

---

## Performance Comparison

| Metric | Sequential | Parallel | Ratio |
|--------|-----------|----------|-------|
| Inference Latency | **3,070 cycles** (30.70 us) | **10 cycles** (100 ns) | 307x faster |
| Throughput | ~32,573 inferences/sec | ~100,000,000 inferences/sec | 307x higher |
| Fmax (achieved) | 100 MHz (WNS = +1.058 ns) | N/A (cannot implement on ZCU106) | - |
| Max Fmax (estimated) | ~112 MHz | ~100 MHz (longer critical paths) | - |

### Latency Breakdown (Sequential)

| Phase | Cycles | Notes |
|-------|--------|-------|
| Layer 1 MAC | 768 + pipeline flush | 12 inputs x 64 neurons, 3-stage pipe |
| Buffer 1 Write | 64 | Transfer 64 values |
| Layer 2 MAC | 2,048 + pipeline flush | 64 inputs x 32 neurons |
| Buffer 2 Write | 32 | Transfer 32 values |
| Layer 3 MAC | 32 + pipeline flush | 32 inputs x 1 neuron |
| Sigmoid + Output | ~10 | Activation + valid |
| **Total** | **3,070** | Measured from GHDL testbench |

---

## Power Consumption

| Metric | Sequential (post-impl) | Parallel (estimated) |
|--------|----------------------:|--------------------:|
| Total On-Chip Power | **0.702 W** | **~355 W** |
| Dynamic Power | 0.110 W | ~354 W |
| Device Static Power | 0.592 W | ~0.592 W |
| Junction Temperature | 25.7 C | >125 C |

> Parallel power is **estimated** by scaling from Fault Detection QNN's actual parallel data (307.01 W) by the MAC ratio (2,848/2,464 = 1.16x).

### Sequential Power by Hierarchy (Post-Implementation)

| Module | Power (W) | % of Dynamic |
|--------|-----------|-------------|
| U_LAYER1 (12->64) | 0.058 | 52.7% |
| U_LAYER2 (64->32) | 0.042 | 38.2% |
| U_LAYER3 (32->1) | 0.001 | 0.9% |
| U_BUFFER1 | 0.003 | 2.7% |
| U_BUFFER2 | 0.002 | 1.8% |
| Clocks + Signals + I/O | 0.004 | 3.6% |
| **Total Dynamic** | **0.110** | **100%** |

---

## Design Architecture Choices

### Sequential Design (`qnn_top`)

**Strategy:** Time-multiplexed MAC with 3-stage pipeline

```
For each output neuron:
  Stage 1: Register weight[i] and input[i]     (cycle N)
  Stage 2: Multiply weight * input              (cycle N+1)
  Stage 3: Accumulate product into 32-bit sum   (cycle N+2)
  Then: Add bias, apply activation, store result
```

**Key Design Decisions:**
1. **Single DSP per layer** - One multiplier reused across all MAC operations
2. **3-stage pipelined MAC** - Overlaps register/multiply/accumulate for throughput
3. **32-bit accumulator (truncated from 64-bit)** - Matches parallel behavior by truncating to 32 bits before extracting Q4.11 result
4. **Inter-layer buffers** - Register arrays (not BRAM) store intermediate activations
5. **FSM controller** - Central `qnn_controller_fsm` sequences layers: IDLE -> L1 -> BUF1 -> L2 -> BUF2 -> L3 -> DONE
6. **Weight ROM** - Shared `qnn_weight_memory` addressed by layer/neuron/input indices

**Pros:**
- Minimal resource usage (3 DSPs, 4.06% LUT)
- Very low power (0.110 W dynamic)
- Easily fits on any Zynq UltraScale+ device
- Room for many QNN instances or other logic

**Cons:**
- 3,070 cycle latency per inference (~30.70 us)
- ~33K inferences/sec throughput
- Not suitable for real-time applications requiring sub-microsecond response

### Parallel Design (`qnn_top_fast`)

**Strategy:** Fully unrolled combinational MAC with registered output

```
All neurons computed simultaneously:
  For each layer, all output neurons:
    accum[n] = SUM(weight[n][i] * input[i]) for all i  (single cycle)
    result[n] = activate(accum[n] + bias[n])
```

**Key Design Decisions:**
1. **One DSP per multiplication** - Every weight*input product gets its own DSP48E2
2. **Combinational accumulation** - All products summed in a single combinational tree
3. **Single-cycle layer computation** - Each layer completes in ~1-2 clock cycles
4. **Direct weight embedding** - Weights hardcoded as constants (no memory lookup)
5. **Same controller FSM** - Shared `qnn_controller_fsm` but layers complete instantly

**Pros:**
- 10 cycle inference latency (100 ns at 100 MHz)
- ~100M inferences/sec throughput
- Near-zero latency for real-time control loops

**Cons:**
- Requires 2,848 DSPs (164.8% of ZCU106 capacity)
- Estimated ~355 W total power at >125 C junction temperature
- Cannot be implemented on ZCU106
- Would need a larger FPGA (e.g., VU9P with 6,840 DSPs) for clean implementation

---

## Functional Equivalence

Both architectures produce **bit-identical outputs** for the same inputs (verified via GHDL simulation):

| Test Case | Input Description | Sequential Output | Parallel Output | Match |
|-----------|------------------|-------------------|-----------------|-------|
| Test 1 | Stable system | 0.0 | 0.0 | Yes |
| Test 2 | Unstable system | 1.0 | 1.0 | Yes |
| Test 3 | All zeros | -0.12109375 | -0.12109375 | Yes |
| Test 4 | Max values | 0.0 | 0.0 | Yes |
| Test 5 | Mixed signs | 1.0 | 1.0 | Yes |

Verified via GHDL simulation with identical test vectors. The sequential design uses the same 32-bit truncation and Q4.11 arithmetic as the parallel design, ensuring functional equivalence.

---

## Recommendation

| Use Case | Recommended Architecture |
|----------|------------------------|
| Stability assessment (ms-level response OK) | **Sequential** - fits easily, very low power |
| Real-time stability monitoring (<1 us) | **Parallel** - but needs larger FPGA |
| Multi-channel monitoring (N instances) | **Sequential** - can fit ~50+ instances on ZCU106 |
| Edge deployment (power-constrained) | **Sequential** - 0.110 W dynamic |
| Research/prototyping | **Sequential** - implementable on ZCU106 |

For the ZCU106 board, the **sequential architecture is the only viable option**. The parallel design requires 2,848 DSPs (164.8% of the 1,728 available) and an estimated ~355 W. A hybrid K-way parallel approach (see `QNN_THREE_PROJECT_COMPARISON.md`) could provide ~16x speedup at <3% DSP utilization while staying under 2.5 W.
