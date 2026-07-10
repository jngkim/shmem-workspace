#!/bin/bash
# Build script for check_cxi_gpu_mapping test program

set -e
cd "$(dirname "$0")"

echo "==================================================================="
echo "Building CXI GPU Memory Mapping Test Program"
echo "==================================================================="
echo ""

# Check for required files
if [ ! -f "check_cxi_gpu_mapping.c" ]; then
    echo "ERROR: check_cxi_gpu_mapping.c not found"
    exit 1
fi

# Check for compiler
if ! command -v icpx &> /dev/null; then
    echo "ERROR: icpx compiler not found"
    echo "Load Intel compiler module: ml load intel"
    exit 1
fi

# Check for libfabric
LIBFABRIC_PATH="/opt/cray/libfabric/2.3.1"
if [ ! -d "$LIBFABRIC_PATH" ]; then
    echo "ERROR: libfabric not found at $LIBFABRIC_PATH"
    exit 1
fi

echo "Compiler: $(icpx --version | head -1)"
echo "Libfabric: $LIBFABRIC_PATH"
echo ""

# Compile
echo "Compiling check_cxi_gpu_mapping..."
icpx -O2 -o check_cxi_gpu_mapping check_cxi_gpu_mapping.c \
  -I${LIBFABRIC_PATH}/include \
  -L${LIBFABRIC_PATH}/lib64 \
  -lfabric -lze_loader

if [ $? -ne 0 ]; then
    echo "ERROR: Compilation failed"
    exit 1
fi

echo ""
echo "✓ Build successful!"
echo ""

# Test the binary
echo "Testing binary with 1 quick test..."
if ./check_cxi_gpu_mapping 1 512 0 2>&1 | grep -qE "Successfully|Test 1:"; then
    echo "✓ Binary works"
else
    echo "✗ Binary test failed"
fi

echo ""
echo "==================================================================="
echo "Usage: ./check_cxi_gpu_mapping [num_tests] [buffer_size_mb] [delay_ms]"
echo "Example: ./check_cxi_gpu_mapping 10 512 100"
echo "==================================================================="
