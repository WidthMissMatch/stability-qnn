#!/usr/bin/env python3
"""
Golden Model for Stability QNN
Architecture: 12 → 64 → 32 → 1
Implements both floating-point and Q4.11 fixed-point versions
"""

import numpy as np
import os
import json


# Q4.11 fixed-point parameters
FRAC_BITS = 11
SCALE_FACTOR = 2**FRAC_BITS  # 2048


def real_to_q4_11(value):
    """Convert floating-point value to Q4.11 integer representation."""
    scaled = int(round(value * SCALE_FACTOR))
    # Saturate to 16-bit signed range
    if scaled > 32767:
        scaled = 32767
    elif scaled < -32768:
        scaled = -32768
    return scaled


def q4_11_to_real(value):
    """Convert Q4.11 integer to floating-point."""
    return value / SCALE_FACTOR


def relu(x):
    """ReLU activation function."""
    return np.maximum(0, x)


def sigmoid(x):
    """Sigmoid activation function."""
    return 1.0 / (1.0 + np.exp(-np.clip(x, -10, 10)))


def sigmoid_fixed(x_int):
    """
    Sigmoid approximation for Q4.11 fixed-point.
    Uses 5-region piecewise linear approximation.
    """
    # Convert to real for easier computation
    x = q4_11_to_real(x_int)

    # 5-region approximation
    if x < -4.0:
        y = 0.0
    elif x < -1.0:
        y = 0.125 * (x + 4.0)
    elif x < 1.0:
        y = 0.25 * x + 0.5
    elif x < 4.0:
        y = 0.125 * (x + 4.0) + 0.5
    else:
        y = 1.0

    return real_to_q4_11(y)


class StabilityQNN:
    """Stability QNN: 12 → 64 → 32 → 1"""

    def __init__(self, use_fixed_point=False):
        """
        Initialize the QNN.

        Args:
            use_fixed_point: If True, use Q4.11 fixed-point arithmetic
        """
        self.use_fixed_point = use_fixed_point
        self.weights = {}

        # Normalization parameters (computed from training dataset)
        # Feature order: tau1, tau2, tau3, tau4, p1, p2, p3, p4, g1, g2, g3, g4
        self.feature_means = np.array([
            5.2500,  5.2500,  5.2500,  5.2500,   # tau1-4
            3.7500, -1.2500, -1.2500, -1.2500,   # p1-4
            0.5250,  0.5250,  0.5250,  0.5250    # g1-4
        ])
        self.feature_stds = np.array([
            2.7424,  2.7424,  2.7424,  2.7424,   # tau1-4
            0.7521,  0.4330,  0.4330,  0.4330,   # p1-4
            0.2742,  0.2742,  0.2742,  0.2742    # g1-4
        ])

    def normalize_input(self, x):
        """
        Normalize input features to match training preprocessing.

        Steps:
        1. Z-score normalization: (x - mean) / std
        2. Scale to [-3.5, 3.5] range for Q4.11 format

        Args:
            x: Raw input features (12,)

        Returns:
            Normalized input features (12,)
        """
        # Z-score normalization
        x_normalized = (x - self.feature_means) / self.feature_stds

        # The z-scored data already has reasonable range
        # For the stability dataset, most features are in [-2, +2] after z-score
        # We'll scale to [-3.5, 3.5] for safety margin in Q4.11
        x_normalized = np.clip(x_normalized, -3.5, 3.5)

        return x_normalized

    def load_weights(self, weight_dir):
        """
        Load weights from meghalya directory.

        Args:
            weight_dir: Path to directory containing .npy weight files
        """
        # Load weights info
        with open(os.path.join(weight_dir, 'weights_info.json'), 'r') as f:
            weights_info = json.load(f)

        print(f"Loaded weights for {len(weights_info['layers'])} layers")

        # Load each layer's weights
        for layer_info in weights_info['layers']:
            layer_idx = layer_info['layer_index']

            for weight_info in layer_info['weights']:
                weight_type = weight_info['type']
                filename = weight_info['filename_npy']

                # Load numpy file
                filepath = os.path.join(weight_dir, filename)
                weights_float = np.load(filepath)

                # Convert to fixed-point if requested
                if self.use_fixed_point:
                    weights_int = np.vectorize(real_to_q4_11)(weights_float)
                    self.weights[f'layer_{layer_idx}_{weight_type}'] = weights_int
                else:
                    self.weights[f'layer_{layer_idx}_{weight_type}'] = weights_float

                print(f"  Layer {layer_idx}: {weights_float.shape}")

    def predict(self, input_vector, normalize=False):
        """
        Run inference on a single input vector.

        Args:
            input_vector: NumPy array of shape (12,) - raw features
            normalize: If True, apply normalization (default: False, model trained on raw data)

        Returns:
            Scalar output value
        """
        # Normalize input if requested (disabled by default - model trained on raw data)
        if normalize:
            x = self.normalize_input(input_vector)
        else:
            x = input_vector

        if self.use_fixed_point:
            return self._predict_fixed(x)
        else:
            return self._predict_float(x)

    def _predict_float(self, x):
        """Floating-point inference."""
        # Layer 0: 12 → 64 + ReLU
        W0 = self.weights['layer_0_kernel']
        b0 = self.weights['layer_0_bias']
        h1 = relu(np.dot(x, W0) + b0)

        # Layer 2: 64 → 32 + ReLU
        W1 = self.weights['layer_2_kernel']
        b1 = self.weights['layer_2_bias']
        h2 = relu(np.dot(h1, W1) + b1)

        # Layer 4: 32 → 1 + Sigmoid
        W2 = self.weights['layer_4_kernel']
        b2 = self.weights['layer_4_bias']
        output = sigmoid(np.dot(h2, W2) + b2)

        return output[0]

    def _predict_fixed(self, x):
        """Fixed-point inference using Q4.11."""
        # Convert input to Q4.11
        x_int = np.array([real_to_q4_11(val) for val in x])

        # Layer 0: 12 → 64 + ReLU
        W0 = self.weights['layer_0_kernel']
        b0 = self.weights['layer_0_bias']

        h1_int = np.zeros(64, dtype=np.int32)
        for j in range(64):
            accum = 0
            for i in range(12):
                accum += x_int[i] * W0[i, j]
            # Shift right by FRAC_BITS to align decimal points
            accum = accum >> FRAC_BITS
            # Add bias
            accum += b0[j]
            # ReLU
            h1_int[j] = max(0, accum)

        # Saturate to 16-bit
        h1_int = np.clip(h1_int, -32768, 32767).astype(np.int16)

        # Layer 2: 64 → 32 + ReLU
        W1 = self.weights['layer_2_kernel']
        b1 = self.weights['layer_2_bias']

        h2_int = np.zeros(32, dtype=np.int32)
        for j in range(32):
            accum = 0
            for i in range(64):
                accum += h1_int[i] * W1[i, j]
            accum = accum >> FRAC_BITS
            accum += b1[j]
            h2_int[j] = max(0, accum)

        h2_int = np.clip(h2_int, -32768, 32767).astype(np.int16)

        # Layer 4: 32 → 1 + Sigmoid
        W2 = self.weights['layer_4_kernel']
        b2 = self.weights['layer_4_bias']

        accum = 0
        for i in range(32):
            accum += h2_int[i] * W2[i, 0]
        accum = accum >> FRAC_BITS
        accum += b2[0]

        # Saturate
        accum = max(-32768, min(32767, accum))

        # Apply sigmoid (fixed-point)
        output_int = sigmoid_fixed(accum)

        # Convert back to float
        return q4_11_to_real(output_int)


def main():
    """Test the golden model."""
    # Weight directory
    weight_dir = "/home/arunupscee/Desktop/xtortion/qnn_64_32_16_2_1/meghalya/Stability_model_weights_quantized"

    # Create models
    print("Initializing floating-point model...")
    model_float = StabilityQNN(use_fixed_point=False)
    model_float.load_weights(weight_dir)

    print("\nInitializing fixed-point model...")
    model_fixed = StabilityQNN(use_fixed_point=True)
    model_fixed.load_weights(weight_dir)

    # Test with random input
    print("\nTesting with random input:")
    test_input = np.random.randn(12) * 0.5

    output_float = model_float.predict(test_input)
    output_fixed = model_fixed.predict(test_input)

    print(f"  Input: {test_input}")
    print(f"  Float output: {output_float:.6f}")
    print(f"  Fixed output: {output_fixed:.6f}")
    print(f"  Difference:   {abs(output_float - output_fixed):.6f}")


if __name__ == "__main__":
    main()
