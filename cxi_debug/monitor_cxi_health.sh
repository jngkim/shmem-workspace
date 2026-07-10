#!/bin/bash
# CXI GPU Memory Mapping Health Monitor
# Usage: ./monitor_cxi_health.sh [num_tests] [buffer_size_mb] [delay_ms]

set -e

cd "$(dirname "$0")"

# Source environment
source config.sh 2>/dev/null || true

# Set required ZE environment variables
export EnableImplicitScaling=0
export NEOReadDebugKeys=1
export FI_CXI_FORCE_ZE_HMEM_SUPPORT=1

NUM_TESTS=${1:-10}
BUFFER_SIZE=${2:-512}
DELAY=${3:-100}

echo "==================================================================="
echo "CXI GPU Memory Mapping Health Check"
echo "==================================================================="
echo "Hostname: $(hostname)"
echo "Date: $(date)"
echo "Tests: ${NUM_TESTS}, Buffer: ${BUFFER_SIZE} MB, Delay: ${DELAY} ms"
echo ""

# Check GPU availability
echo "--- GPU Devices ---"
sycl-ls 2>/dev/null | grep "level_zero" || echo "WARNING: No GPUs detected"
echo ""

# Check CXI devices
echo "--- CXI Devices ---"
ls -la /dev/cxi* 2>/dev/null | grep -v "cxi_sbl" || echo "ERROR: No CXI devices found"
echo ""

# Check CXI driver version
echo "--- CXI Driver ---"
rpm -q cray-cxi-driver-kmp-default 2>/dev/null || echo "CXI driver package not found"
echo ""

# Check libfabric version
echo "--- Libfabric ---"
fi_info -V 2>/dev/null | head -3
echo ""

# Check for memory limits
echo "--- System Resources ---"
echo "Memory: $(free -h | grep Mem | awk '{print $3 " used / " $2 " total"}')"
ulimit -l | grep -q unlimited && echo "Locked memory: unlimited" || echo "Locked memory: $(ulimit -l) KB"
echo ""

# Check for CXI errors in dmesg (if accessible)
echo "--- Recent CXI Errors (if accessible) ---"
dmesg 2>/dev/null | grep -i "cxi\|cxil" | tail -10 || echo "dmesg not accessible (requires root)"
echo ""

# Run the diagnostic test
echo "--- Running CXI GPU Mapping Tests ---"
if [ ! -f check_cxi_gpu_mapping ]; then
    echo "ERROR: check_cxi_gpu_mapping not found. Compile with:"
    echo "  icpx -O2 -o check_cxi_gpu_mapping check_cxi_gpu_mapping.c -I/opt/cray/libfabric/2.3.1/include -L/opt/cray/libfabric/2.3.1/lib64 -lfabric -lze_loader"
    exit 1
fi

./check_cxi_gpu_mapping ${NUM_TESTS} ${BUFFER_SIZE} ${DELAY}
RESULT=$?

echo ""
echo "==================================================================="
if [ $RESULT -eq 0 ]; then
    echo "RESULT: CXI GPU mapping is HEALTHY"
elif [ $RESULT -eq 1 ]; then
    echo "RESULT: CXI GPU mapping is INTERMITTENT - investigate further"
    echo ""
    echo "Possible causes:"
    echo "  1. Memory fragmentation - try smaller buffer sizes"
    echo "  2. Resource exhaustion - check for other jobs using GPUs/CXI"
    echo "  3. Stale CXI state - may need to reset CXI devices"
elif [ $RESULT -eq 2 ]; then
    echo "RESULT: CXI GPU mapping is BROKEN"
    echo ""
    echo "Possible causes:"
    echo "  1. CXI driver doesn't support GPU DMABUF"
    echo "  2. Intel GPU driver version incompatible with CXI"
    echo "  3. Missing kernel configuration"
    echo ""
    echo "Workaround: Use ISHMEM_RUNTIME=MPI instead of OPENSHMEM"
fi
echo "==================================================================="

exit $RESULT
