# Integration Tests

This directory contains integration-level testbenches for layer engines and controller.

## Planned Testbenches

### 1. tb_layer_engine_64_12.vhd
- **Purpose**: Test Layer 1 engine (12 inputs → 64 outputs + ReLU)
- **Test Cases**:
  - Single inference with known input
  - Verify MAC operations (12 × 64 = 768 weights)
  - Verify ReLU activation
  - Verify parallel output (64 neurons)
  - Check computation timing
  - Compare against golden model

### 2. tb_layer_engine_32_64.vhd
- **Purpose**: Test Layer 2 engine (64 inputs → 32 outputs + ReLU)
- **Test Cases**:
  - Single inference with known input
  - Verify MAC operations (64 × 32 = 2048 weights)
  - Verify ReLU activation
  - Verify parallel output (32 neurons)
  - Check computation timing
  - Compare against golden model

### 3. tb_layer_engine_1_32.vhd
- **Purpose**: Test Layer 3 engine (32 inputs → 1 output + Sigmoid)
- **Test Cases**:
  - Single inference with known input
  - Verify MAC operations (32 × 1 = 32 weights)
  - Verify sigmoid activation
  - Verify final output
  - Check computation timing
  - Compare against golden model
  - Test threshold for binary classification (stable/unstable)

### 4. tb_qnn_controller.vhd
- **Purpose**: Test FSM controller
- **Test Cases**:
  - State transitions: IDLE → LAYER1 → LAYER2 → LAYER3 → DONE
  - Control signal generation per state
  - Layer enable signals
  - Buffer write enables
  - Done flag assertion
  - Reset to IDLE
  - Multiple consecutive inferences

## Test Strategy
- Test each layer engine with its buffer
- Use weight memory with actual quantized weights
- Golden model comparison for accuracy
- Timing verification (cycles per layer)
- Integration with adjacent components
