# System Tests

This directory contains system-level testbenches for the complete QNN.

## Planned Testbenches

### 1. tb_qnn_top_fast.vhd (PRIMARY)
- **Purpose**: End-to-end testing of complete QNN system
- **Architecture**: 12 → 64 → 32 → 1 (inference-only)
- **Test Cases**:

#### Basic Functionality
1. **Single Inference**
   - Load 12 inputs from dataset sample
   - Run complete inference pipeline
   - Verify output (stable/unstable classification)
   - Check done flag
   - Compare with golden model

2. **Multiple Inferences**
   - Run 100 random dataset samples
   - Verify >99% accuracy target
   - Check consistency across runs
   - Verify no state corruption between inferences

3. **Edge Cases**
   - All-zero inputs
   - Maximum positive values (Q4.11 = 7.999)
   - Minimum negative values (Q4.11 = -8.0)
   - Mixed extreme values
   - Boundary classification cases

4. **Timing Verification**
   - Total cycles per inference
   - Layer 1: 12 cycles (12 inputs, parallel processing)
   - Layer 2: 64 cycles
   - Layer 3: 32 cycles
   - Total expected: ~110-120 cycles

#### Dataset Integration
5. **Smart Grid Stability Dataset**
   - Source: `/home/arunupscee/Desktop/xtortion/qnn_64_32_16_2_1/Smart Grid Stability/smart_grid_stability_augmented.csv`
   - Test subset: 100-1000 samples
   - Features: tau1-4, p1-4, g1-4 (12 inputs)
   - Labels: Binary (stable=0, unstable=1)
   - Accuracy target: >99%

6. **Golden Model Comparison**
   - Python golden model: `tools/golden_model.py`
   - Bit-accurate comparison
   - Fixed-point Q4.11 format
   - Layer-by-layer output verification

## Test Infrastructure

### Dataset Preparation
```bash
cd tools
python test_on_dataset.py --samples 100
```

### Golden Model Usage
```python
from golden_model import QNNGoldenModel
model = QNNGoldenModel()
output = model.inference(input_vector)  # 12 inputs → 1 output
```

### Testbench Structure
```vhdl
entity tb_qnn_top_fast is
end tb_qnn_top_fast;

architecture behavior of tb_qnn_top_fast is
    -- Load test vectors from file
    -- Apply inputs to qnn_top_fast
    -- Capture outputs
    -- Compare with expected values
    -- Assert success/failure
end behavior;
```

## Success Criteria
- All test cases pass
- >99% accuracy on dataset subset
- Bit-accurate match with golden model
- Timing requirements met
- No synthesis/simulation errors

## Future Enhancements
- Co-simulation with Python
- Automated test vector generation
- Coverage analysis
- Performance profiling
