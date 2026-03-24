# Unit Tests

This directory contains unit-level testbenches for individual components.

## Planned Testbenches

### 1. tb_activation_relu.vhd
- **Purpose**: Test ReLU activation function
- **Test Cases**:
  - Positive inputs (pass-through)
  - Negative inputs (clamp to zero)
  - Zero input
  - Maximum positive value
  - Minimum negative value

### 2. tb_activation_sigmoid.vhd
- **Purpose**: Test sigmoid activation function
- **Test Cases**:
  - Zero input (should output ~0.5)
  - Large positive input (should saturate to ~1)
  - Large negative input (should saturate to ~0)
  - Mid-range values
  - Verify Q4.11 fixed-point accuracy

### 3. tb_inter_layer_buffer_64.vhd
- **Purpose**: Test 64-neuron buffer (Layer 1 output)
- **Test Cases**:
  - Sequential write of 64 values
  - Parallel read verification
  - Write-then-read timing
  - Reset functionality

### 4. tb_inter_layer_buffer_32.vhd
- **Purpose**: Test 32-neuron buffer (Layer 2 output)
- **Test Cases**:
  - Sequential write of 32 values
  - Parallel read verification
  - Write-then-read timing
  - Reset functionality

### 5. tb_qnn_weight_memory.vhd
- **Purpose**: Test weight memory module
- **Test Cases**:
  - Address sequencing for all 2,945 weights
  - Correct weight retrieval per layer
  - Layer selection (Layer 1: 768, Layer 2: 2048, Layer 3: 32)
  - Reset and initialization

## Test Strategy
- Each component tested in isolation
- Stimulus from text files or inline constants
- Self-checking with assertions
- VCD waveform generation for debugging
