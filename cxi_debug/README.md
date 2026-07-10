# CXI GPU Memory Mapping Diagnostic Tools

This directory contains tools to diagnose failures when using ishmem with `ISHMEM_RUNTIME=OPENSHMEM` and SOS compiled with `--enable-ofi-hmem`.

## Problem Overview

The CXI provider's HMEM (Heterogeneous Memory) support for Intel Level Zero GPUs fails when SOS tries to register GPU memory for RDMA operations. The error manifests as:
```
cxil_map: write error
fi_mr_regattr (heap) failed
Transport init failed (-14)
```

**Current Status (as of 2026-07-10):**
- Tested on nodes: x1921c2s7b0n0, x1921c1s1b0n0
- Result: 100% failure rate (not intermittent, consistently broken)
- Root cause: CXI kernel driver cannot map Level Zero GPU memory

**Workaround:** Use `ISHMEM_RUNTIME=MPI` (already configured in `~/shmem-workspace/config.sh`)

## Quick Start

### Check if CXI GPU mapping works:
```bash
cd ~/shmem-workspace/cxi_check
./quick_cxi_check.sh
```

**Outputs:**
- ✓ HEALTHY = CXI can map GPU memory (ishmem OPENSHMEM will work)
- ✗ BROKEN = CXI cannot map GPU memory (ishmem OPENSHMEM will fail)
- ⚠ INTERMITTENT = Some tests pass, some fail (unreliable)

### Monitor over time (for intermittent issues):
```bash
cd ~/shmem-workspace/cxi_check
./continuous_cxi_monitor.sh my_run.log 60 5 512 &
```

Logs results every 60 seconds to identify patterns in intermittent failures.

### Check system resources:
```bash
cd ~/shmem-workspace/cxi_check
./check_cxi_resources.sh
```

Shows CXI device statistics, GPU memory usage, and processes holding devices.

## Files

| File | Purpose |
|------|---------|
| **quick_cxi_check.sh** | Fast check (5 tests, ~5 seconds) - run this before jobs |
| **check_cxi_gpu_mapping** | C binary that tests fi_mr_regattr with GPU memory |
| **check_cxi_gpu_mapping.c** | Source code for the test program (minimal reproducer) |
| **build.sh** | Build script to compile check_cxi_gpu_mapping.c |
| **monitor_cxi_health.sh** | Comprehensive health check with system diagnostics |
| **check_cxi_resources.sh** | Check CXI device stats, GPU memory, running processes |
| **continuous_cxi_monitor.sh** | Long-running monitor with timestamped logging |
| **CXI_GPU_DIAGNOSTICS.md** | Complete documentation and troubleshooting guide |
| **README.md** | This file |

## Usage Examples

### Basic Testing
```bash
# Quick check (5 tests, 5 seconds)
./quick_cxi_check.sh

# More thorough check (20 tests with 512MB buffers)
./monitor_cxi_health.sh 20 512 100

# Check on specific node
ssh x1921c1s1b0n0 "cd ~/shmem-workspace/cxi_check && ./quick_cxi_check.sh"
```

### Continuous Monitoring
```bash
# Monitor every 5 minutes, log to file
nohup ./continuous_cxi_monitor.sh overnight.log 300 3 512 &

# View live results
tail -f overnight.log

# Analyze results
grep "Status:" overnight.log | sort | uniq -c
grep FAIL overnight.log | wc -l
```

### Resource Checking
```bash
# Capture system state during failure
./check_cxi_resources.sh > failure_state.txt

# Compare before/after running workload
./check_cxi_resources.sh > before.txt
# ... run your workload ...
./check_cxi_resources.sh > after.txt
diff before.txt after.txt
```

## When to Use These Tools

### 1. Before Submitting Jobs
Run `quick_cxi_check.sh` to verify CXI GPU mapping status on your allocated nodes.

### 2. After Job Failures
If your ishmem OPENSHMEM job fails with "cxil_map" or "fi_mr_regattr" errors:
```bash
./quick_cxi_check.sh              # Check if it's a CXI HMEM issue
./check_cxi_resources.sh          # Look for resource exhaustion
```

### 3. Investigating Intermittent Failures
If the issue comes and goes:
```bash
# Start continuous monitoring
nohup ./continuous_cxi_monitor.sh debug_$(date +%Y%m%d).log 60 5 512 &

# Let it run for hours/days, then analyze
grep "Status:" debug_*.log | sort | uniq -c
```

### 4. Reporting to HPE/Cray
Gather diagnostic data:
```bash
# System info
hostname; uname -a
rpm -q cray-cxi-driver-kmp-default cray-libcxi libfabric

# Test results
./monitor_cxi_health.sh 20 512 100 > cxi_test_results.txt

# Resource state
./check_cxi_resources.sh > cxi_resources.txt

# Minimal reproducer
tar czf cxi_debug.tar.gz check_cxi_gpu_mapping.c cxi_test_results.txt cxi_resources.txt
```

## Test Result Interpretation

| Result | Meaning | Action |
|--------|---------|--------|
| **HEALTHY (0% failures)** | CXI can map GPU memory | ishmem OPENSHMEM should work |
| **BROKEN (100% failures)** | CXI cannot map GPU memory | Use `ISHMEM_RUNTIME=MPI` |
| **INTERMITTENT (some failures)** | Unreliable GPU mapping | Run continuous monitor to find patterns |

## Known Issues

**Current Status (2026-07-10):**
- CXI HMEM support for Intel ZE GPUs is **consistently broken** on Florence
- All tests fail with `cxil_map: write error (-14, Bad address)`
- Affects all compute nodes tested (x1921c2s7b0n0, x1921c1s1b0n0)
- Root cause: CXI kernel driver cannot map Level Zero GPU memory
- Workaround: Use `ISHMEM_RUNTIME=MPI` (already set in `~/shmem-workspace/config.sh`)

**Why This Happens:**
- CXI provider advertises `FI_HMEM_ZE` support but it's marked "for testing only" in documentation
- Kernel-level failure in `cxil_map()` syscall suggests missing DMABUF support between Intel GPU driver and CXI driver
- May require newer CXI driver or kernel patches from HPE/Cray

## Building the Test Program

The compiled binary `check_cxi_gpu_mapping` is already provided, but if you need to rebuild:

### Prerequisites
- Intel C++ compiler (`icpx`)
- Cray libfabric 2.3.1 (`/opt/cray/libfabric/2.3.1`)
- Level Zero loader (`-lze_loader`)

### Build Command
```bash
cd ~/shmem-workspace/cxi_check

# Compile the test program
icpx -O2 -o check_cxi_gpu_mapping check_cxi_gpu_mapping.c \
  -I/opt/cray/libfabric/2.3.1/include \
  -L/opt/cray/libfabric/2.3.1/lib64 \
  -lfabric -lze_loader

# Verify it works
./check_cxi_gpu_mapping 3 512 0
```

### Build Script (Optional)
You can also create a build script:
```bash
cat > build.sh << 'EOF'
#!/bin/bash
set -e
cd "$(dirname "$0")"

echo "Building check_cxi_gpu_mapping..."
icpx -O2 -o check_cxi_gpu_mapping check_cxi_gpu_mapping.c \
  -I/opt/cray/libfabric/2.3.1/include \
  -L/opt/cray/libfabric/2.3.1/lib64 \
  -lfabric -lze_loader

echo "Build successful!"
./check_cxi_gpu_mapping 1 512 0 | grep -E "Successfully|FAIL"
EOF

chmod +x build.sh
./build.sh
```

## Complete Workflow Example

### Initial Setup (First Time)
```bash
cd ~/shmem-workspace/cxi_check

# Optional: Rebuild the test program
./build.sh

# Run quick check
./quick_cxi_check.sh
```

### Daily Usage
```bash
cd ~/shmem-workspace/cxi_check

# Before your job - quick check
./quick_cxi_check.sh

# If BROKEN, your ishmem OPENSHMEM jobs will fail
# Workaround: ensure ISHMEM_RUNTIME=MPI in your config
```

### Investigating Issues
```bash
cd ~/shmem-workspace/cxi_check

# Detailed diagnostics
./monitor_cxi_health.sh 20 512 100 > diagnosis.txt

# Check resources
./check_cxi_resources.sh >> diagnosis.txt

# For intermittent failures - long-term monitoring
nohup ./continuous_cxi_monitor.sh continuous_$(date +%Y%m%d).log 300 5 512 &

# Check progress
tail -f continuous_*.log

# Stop monitoring
pkill -f continuous_cxi_monitor
```

## See Also

- **CXI_GPU_DIAGNOSTICS.md** - Complete troubleshooting guide with detailed analysis
- **build.sh** - Build script for the test program
- **~/shmem-workspace/config.sh** - Environment configuration (already sets ISHMEM_RUNTIME=MPI)
- `/opt/cray/libfabric/2.3.1/share/man/man7/fi_cxi.7` - CXI provider documentation
