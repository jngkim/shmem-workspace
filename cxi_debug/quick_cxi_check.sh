#!/bin/bash
# Quick CXI GPU mapping check - run this before/after your ishmem jobs

cd "$(dirname "$0")"
source config.sh 2>/dev/null || true

export EnableImplicitScaling=0
export NEOReadDebugKeys=1
export FI_CXI_FORCE_ZE_HMEM_SUPPORT=1

echo "======================================================================"
echo "Quick CXI GPU Mapping Check - $(date)"
echo "======================================================================"

# Run a quick test
output=$(./check_cxi_gpu_mapping 5 512 0 2>&1)
result=$?
echo "$output" | grep -E "Test|Summary|Status"

echo ""
if [ $result -eq 0 ]; then
    echo "✓ Result: CXI GPU mapping is WORKING"
    echo "  Your ishmem OPENSHMEM jobs should work"
elif [ $result -eq 2 ]; then
    echo "✗ Result: CXI GPU mapping is BROKEN"
    echo "  Your ishmem OPENSHMEM jobs will FAIL"
    echo "  Workaround: Use ISHMEM_RUNTIME=MPI"
else
    echo "⚠ Result: CXI GPU mapping is FLAKY"
    echo "  Your ishmem OPENSHMEM jobs may fail intermittently"
    echo "  Recommended: Run continuous_cxi_monitor.sh to track patterns"
fi

echo "======================================================================"
