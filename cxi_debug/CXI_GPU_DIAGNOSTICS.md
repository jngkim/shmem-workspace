# CXI GPU Memory Mapping Diagnostics

## Problem
ishmem with `ISHMEM_RUNTIME=OPENSHMEM` fails intermittently with:
```
cxil_map: write error
fi_mr_regattr (heap) failed
Transport init failed (-14)
```

This occurs when SOS (Sandia OpenSHMEM) with `--enable-ofi-hmem` tries to register Intel Level Zero GPU memory with the CXI provider.

## Diagnostic Tools

### 1. Quick Health Check
**File:** `monitor_cxi_health.sh`

**Usage:**
```bash
cd ~/shmem-workspace
./monitor_cxi_health.sh [num_tests] [buffer_size_mb] [delay_ms]
```

**Example:**
```bash
# Run 10 tests with 512MB buffers, 100ms delay between tests
./monitor_cxi_health.sh 10 512 100
```

**Output:**
- Exit code 0: HEALTHY (CXI can map GPU memory)
- Exit code 1: INTERMITTENT (some failures)
- Exit code 2: BROKEN (all failures)

### 2. Resource Usage Check
**File:** `check_cxi_resources.sh`

**Usage:**
```bash
./check_cxi_resources.sh
```

**Checks:**
- CXI device statistics and error counters
- GPU memory usage
- Processes holding CXI/GPU devices
- System memory pressure
- Kernel messages

### 3. Continuous Monitoring
**File:** `continuous_cxi_monitor.sh`

**Usage:**
```bash
# Monitor every 60 seconds, run 3 tests each time, 512MB buffers
./continuous_cxi_monitor.sh cxi_health.log 60 3 512
```

**Purpose:**
- Continuously test CXI GPU mapping over time
- Log results with timestamps
- Track success/failure patterns
- Capture system state during failures

**Run in background:**
```bash
nohup ./continuous_cxi_monitor.sh cxi_health.log 60 3 512 > monitor.out 2>&1 &
```

**Analyze logs:**
```bash
# Show failures only
grep "FAIL\|BROKEN\|INTERMITTENT" cxi_health.log

# Count success rate
grep "Status:" cxi_health.log | sort | uniq -c

# Show system state during failures
grep -A 5 "System state at failure" cxi_health.log
```

### 4. Direct Test Program
**File:** `check_cxi_gpu_mapping`

**Usage:**
```bash
# Run 20 tests with 256MB buffers, 50ms delay
./check_cxi_gpu_mapping 20 256 50
```

**Purpose:**
- Low-level test of CXI GPU memory registration
- Minimal reproducer isolating the issue
- Useful for reporting bugs to HPE/Cray

## Investigating Intermittent Failures

### Step 1: Establish Baseline
```bash
# Run 50 quick tests
./monitor_cxi_health.sh 50 512 10
```

If some pass and some fail → INTERMITTENT issue

### Step 2: Identify Patterns

Run continuous monitoring during normal workload:
```bash
./continuous_cxi_monitor.sh cxi_health_$(date +%Y%m%d).log 30 5 512 &
```

Check correlation with:
- **Time of day**: Are failures more common at certain times?
- **System load**: Check `uptime` during failures
- **Other jobs**: Are other users running GPU/CXI workloads?
- **Memory fragmentation**: Does it fail after many allocations?

### Step 3: Test Different Conditions

**Try smaller buffers:**
```bash
# 128MB instead of 512MB
./monitor_cxi_health.sh 20 128 100
```

**Try different GPUs:**
```bash
# In test program, modify device index
# Or use ZE_AFFINITY_MASK to select specific GPUs
ZE_AFFINITY_MASK=0 ./check_cxi_gpu_mapping 10 512 100
ZE_AFFINITY_MASK=1 ./check_cxi_gpu_mapping 10 512 100
```

**Check after system idle:**
```bash
# Wait for system to be quiet, then test
sleep 300 && ./monitor_cxi_health.sh 10 512 100
```

### Step 4: Check for Resource Leaks

```bash
# Before running any tests
./check_cxi_resources.sh > before.txt

# Run your workload (that fails)
# ...

# After failure
./check_cxi_resources.sh > after.txt

# Compare
diff before.txt after.txt
```

Look for:
- Increased map_fail_count
- Stale LNI entries
- Zombie processes holding devices

## Common Causes of Intermittent Failures

1. **Memory Fragmentation**
   - GPU memory gets fragmented after many allocations
   - **Test:** Restart job, run test immediately
   - **Workaround:** Use smaller buffers

2. **Resource Exhaustion**
   - CXI driver has limited mapping resources
   - **Test:** Check `map_count` in CXI stats
   - **Workaround:** Ensure clean shutdown of previous jobs

3. **Concurrent Access**
   - Multiple processes competing for CXI/GPU resources
   - **Test:** Run when system is idle
   - **Check:** `lsof /dev/cxi*` and `lsof /dev/dri/*`

4. **Thermal Throttling**
   - GPU throttling affects memory operations
   - **Check:** GPU temperatures with `xpu-smi`

5. **Stale Kernel State**
   - CXI driver in bad state after previous crash
   - **Workaround:** Reload CXI module (requires root):
     ```bash
     sudo modprobe -r cxi_user cxi_core
     sudo modprobe cxi_core cxi_user
     ```

## Workarounds

### Option 1: Use MPI Runtime (Recommended)
In your config or environment:
```bash
export ISHMEM_RUNTIME=MPI
```

This avoids the CXI HMEM registration entirely.

### Option 2: Rebuild SOS without HMEM
If you don't need GPU-direct RDMA over CXI:
```bash
cd ~/shmem-workspace/repos/SOS
./configure --prefix=... --without-ofi-hmem ...
make && make install
```

Then rebuild ishmem against this SOS.

### Option 3: Retry Logic
Add retry logic in your application to handle transient failures:
```bash
#!/bin/bash
for i in {1..5}; do
    if mpirun -np 2 ishmrun examples/1_helloworld; then
        exit 0
    fi
    echo "Attempt $i failed, retrying..."
    sleep 2
done
exit 1
```

## Reporting to HPE/Cray

If you need to report this issue, include:

1. **System info:**
   ```bash
   hostname
   uname -a
   rpm -q cray-cxi-driver-kmp-default cray-libcxi libfabric
   ```

2. **Reproducer:** `check_cxi_gpu_mapping.c` (minimal test case)

3. **Logs from monitoring:**
   ```bash
   ./continuous_cxi_monitor.sh cxi_debug.log 10 10 512
   # Let it run for 10 minutes, then attach cxi_debug.log
   ```

4. **Resource state:**
   ```bash
   ./check_cxi_resources.sh > cxi_resources.txt
   ```

5. **Success rate:** Document how often it fails (e.g., "50% of tests fail")

## Quick Reference

| Scenario | Command |
|----------|---------|
| Quick check current state | `./monitor_cxi_health.sh 5 512 100` |
| Overnight monitoring | `nohup ./continuous_cxi_monitor.sh overnight.log 300 3 512 &` |
| Test after reboot | `./monitor_cxi_health.sh 20 512 50` |
| Check resources | `./check_cxi_resources.sh` |
| Analyze log | `grep FAIL cxi_health.log \| wc -l` |
| View log live | `tail -f cxi_health.log` |

## Environment Variables

These are already set in `~/shmem-workspace/config.sh`:
```bash
export EnableImplicitScaling=0      # Required for CXI ZE support
export NEOReadDebugKeys=1            # Required for CXI ZE support
export FI_CXI_FORCE_ZE_HMEM_SUPPORT=1   # Force enable (testing only)
export ISHMEM_RUNTIME=MPI            # Use MPI instead of OPENSHMEM
```

To test with OPENSHMEM anyway:
```bash
cd ~/shmem-workspace
source config.sh
export ISHMEM_RUNTIME=OPENSHMEM
mpirun -np 2 ishmrun examples/1_helloworld
```
