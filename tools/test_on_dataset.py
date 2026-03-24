#!/usr/bin/env python3
"""
Test Stability QNN on smart_grid_stability_augmented.csv
Evaluates both floating-point and Q4.11 fixed-point implementations
Generates accuracy metrics and comparison reports
"""

import numpy as np
import pandas as pd
import sys
import os
from pathlib import Path

# Add current directory to path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from golden_model import StabilityQNN, real_to_q4_11, q4_11_to_real


def load_dataset(dataset_path):
    """Load and preprocess the stability dataset."""
    print(f"Loading dataset from: {dataset_path}")
    df = pd.read_csv(dataset_path)

    print(f"Dataset shape: {df.shape}")
    print(f"Columns: {df.columns.tolist()}")

    # Assuming last column is the label (stabf or stab)
    # First 12 columns are features
    if 'stabf' in df.columns:
        X = df.drop('stabf', axis=1).values
        y = df['stabf'].values
    elif 'stab' in df.columns:
        X = df.drop('stab', axis=1).values
        y = df['stab'].values
    else:
        # Assume last column is label
        X = df.iloc[:, :-1].values
        y = df.iloc[:, -1].values

    # Take first 12 features if more are present
    if X.shape[1] > 12:
        print(f"Using first 12 features out of {X.shape[1]}")
        X = X[:, :12]

    print(f"Features shape: {X.shape}")
    print(f"Labels shape: {y.shape}")
    print(f"Unique labels: {np.unique(y)}")

    # Convert string labels to integers if needed
    if y.dtype == object or y.dtype.kind == 'U':
        print(f"Converting string labels to integers...")
        unique_labels = np.unique(y)
        label_map = {label: i for i, label in enumerate(unique_labels)}
        print(f"  Label mapping: {label_map}")
        y = np.array([label_map[label] for label in y])

    return X, y


def evaluate_model(model, X, y, model_name="Model"):
    """Evaluate model on dataset."""
    print(f"\n{'='*60}")
    print(f"Evaluating {model_name}")
    print(f"{'='*60}")

    predictions = []
    num_samples = len(X)

    # Test on subset for speed (or all if small)
    test_samples = min(1000, num_samples)
    print(f"Testing on {test_samples} samples out of {num_samples}")

    for i in range(test_samples):
        if (i + 1) % 100 == 0:
            print(f"  Processed {i+1}/{test_samples} samples...")

        output = model.predict(X[i])
        predictions.append(output)

    predictions = np.array(predictions)
    y_test = y[:test_samples]

    # Convert predictions to binary (threshold at 0.5)
    y_pred = (predictions > 0.5).astype(int)

    # Calculate metrics
    accuracy = np.mean(y_pred.flatten() == y_test.flatten())

    # Confusion matrix
    tp = np.sum((y_pred == 1) & (y_test == 1))
    tn = np.sum((y_pred == 0) & (y_test == 0))
    fp = np.sum((y_pred == 1) & (y_test == 0))
    fn = np.sum((y_pred == 0) & (y_test == 1))

    precision = tp / (tp + fp) if (tp + fp) > 0 else 0
    recall = tp / (tp + fn) if (tp + fn) > 0 else 0
    f1 = 2 * precision * recall / (precision + recall) if (precision + recall) > 0 else 0

    print(f"\nResults:")
    print(f"  Accuracy:  {accuracy*100:.2f}%")
    print(f"  Precision: {precision*100:.2f}%")
    print(f"  Recall:    {recall*100:.2f}%")
    print(f"  F1 Score:  {f1*100:.2f}%")
    print(f"\nConfusion Matrix:")
    print(f"  TP: {tp:5d}  FP: {fp:5d}")
    print(f"  FN: {fn:5d}  TN: {tn:5d}")

    # Output statistics
    print(f"\nOutput Statistics:")
    print(f"  Mean:   {predictions.mean():.4f}")
    print(f"  Std:    {predictions.std():.4f}")
    print(f"  Min:    {predictions.min():.4f}")
    print(f"  Max:    {predictions.max():.4f}")

    return {
        'accuracy': accuracy,
        'precision': precision,
        'recall': recall,
        'f1': f1,
        'predictions': predictions,
        'confusion_matrix': {'tp': tp, 'tn': tn, 'fp': fp, 'fn': fn}
    }


def compare_models(results_float, results_fixed):
    """Compare floating-point and fixed-point results."""
    print(f"\n{'='*60}")
    print(f"COMPARISON: Float vs Fixed-Point")
    print(f"{'='*60}")

    print(f"\nAccuracy:")
    print(f"  Float:       {results_float['accuracy']*100:.2f}%")
    print(f"  Fixed-Point: {results_fixed['accuracy']*100:.2f}%")
    print(f"  Difference:  {abs(results_float['accuracy'] - results_fixed['accuracy'])*100:.2f}%")

    print(f"\nF1 Score:")
    print(f"  Float:       {results_float['f1']*100:.2f}%")
    print(f"  Fixed-Point: {results_fixed['f1']*100:.2f}%")
    print(f"  Difference:  {abs(results_float['f1'] - results_fixed['f1'])*100:.2f}%")

    # Prediction differences
    pred_diff = np.abs(results_float['predictions'] - results_fixed['predictions'])
    print(f"\nPrediction Differences:")
    print(f"  Mean abs diff:  {pred_diff.mean():.6f}")
    print(f"  Max abs diff:   {pred_diff.max():.6f}")
    print(f"  Std abs diff:   {pred_diff.std():.6f}")

    # Agreement on predictions
    y_pred_float = (results_float['predictions'] > 0.5).astype(int)
    y_pred_fixed = (results_fixed['predictions'] > 0.5).astype(int)
    agreement = np.mean(y_pred_float == y_pred_fixed)
    print(f"\nPrediction Agreement: {agreement*100:.2f}%")


def main():
    """Main test function."""
    # Dataset path
    dataset_path = "/home/arunupscee/Desktop/xtortion/qnn_64_32_16_2_1/Smart Grid Stability/smart_grid_stability_augmented.csv"

    # Weight directory
    weight_dir = "/home/arunupscee/Desktop/xtortion/qnn_64_32_16_2_1/meghalya/Stability_model_weights_quantized"

    print("="*60)
    print("STABILITY QNN - Dataset Evaluation")
    print("="*60)

    # Load dataset
    X, y = load_dataset(dataset_path)

    # Create models
    print("\nInitializing models...")
    model_float = StabilityQNN(use_fixed_point=False)
    model_fixed = StabilityQNN(use_fixed_point=True)

    print("Loading weights...")
    model_float.load_weights(weight_dir)
    model_fixed.load_weights(weight_dir)

    # Evaluate floating-point model
    results_float = evaluate_model(model_float, X, y, "Floating-Point Model")

    # Evaluate fixed-point model
    results_fixed = evaluate_model(model_fixed, X, y, "Q4.11 Fixed-Point Model")

    # Compare results
    compare_models(results_float, results_fixed)

    # Summary
    print(f"\n{'='*60}")
    print(f"SUMMARY")
    print(f"{'='*60}")
    print(f"Architecture: 12 → 64 → 32 → 1")
    print(f"Parameters:   2,945")
    print(f"Dataset:      smart_grid_stability_augmented.csv ({len(X)} samples)")
    print(f"Test samples: {min(1000, len(X))}")
    print(f"\nFloat Accuracy:       {results_float['accuracy']*100:.2f}%")
    print(f"Fixed-Point Accuracy: {results_fixed['accuracy']*100:.2f}%")
    print(f"Accuracy Loss:        {abs(results_float['accuracy'] - results_fixed['accuracy'])*100:.2f}%")
    print(f"\nQ4.11 Quantization Impact: {'✅ Minimal' if abs(results_float['accuracy'] - results_fixed['accuracy']) < 0.01 else '⚠️ Significant'}")
    print(f"{'='*60}")


if __name__ == "__main__":
    main()
