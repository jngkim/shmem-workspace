#!/bin/bash
# Check CXI resource usage and potential issues

echo "=== CXI Resource Usage Check ==="
echo "Date: $(date)"
echo ""

# Check CXI device statistics
echo "--- CXI Device Statistics ---"
for dev in /sys/class/cxi/cxi*; do
    if [ -d "$dev" ]; then
        devname=$(basename $dev)
        echo "$devname:"

        # Check if stats directory exists
        if [ -d "$dev/device/cxil_stats" ]; then
            echo "  Map operations:"
            cat "$dev/device/cxil_stats/map_count" 2>/dev/null && echo -n "    map_count: " && cat "$dev/device/cxil_stats/map_count" 2>/dev/null || echo "    N/A"
            cat "$dev/device/cxil_stats/unmap_count" 2>/dev/null && echo -n "    unmap_count: " && cat "$dev/device/cxil_stats/unmap_count" 2>/dev/null || echo "    N/A"
            cat "$dev/device/cxil_stats/map_fail_count" 2>/dev/null && echo -n "    map_fail_count: " && cat "$dev/device/cxil_stats/map_fail_count" 2>/dev/null || echo "    N/A"
        fi

        # Check error counters
        if [ -d "$dev/device" ]; then
            find "$dev/device" -name "*error*" -o -name "*fail*" 2>/dev/null | while read f; do
                val=$(cat "$f" 2>/dev/null)
                [ -n "$val" ] && [ "$val" != "0" ] && echo "  $(basename $f): $val"
            done
        fi
    fi
done
echo ""

# Check for memory leaks or stale mappings
echo "--- CXI LNI (Logical Network Interface) Status ---"
for dev in /sys/class/cxi/cxi*; do
    if [ -d "$dev/device/lni" ]; then
        devname=$(basename $dev)
        echo "$devname LNI info:"
        ls -la "$dev/device/lni/" 2>/dev/null | head -20
    fi
done
echo ""

# Check GPU memory usage
echo "--- GPU Memory Usage ---"
xpu-smi dump -d 0 -m 1 2>/dev/null | grep -i memory || echo "xpu-smi not available"
echo ""

# Check for zombie processes holding CXI/GPU resources
echo "--- Processes Using CXI Devices ---"
lsof /dev/cxi* 2>/dev/null | head -20 || echo "No processes or lsof unavailable"
echo ""

echo "--- Processes Using GPU Devices ---"
lsof /dev/dri/* 2>/dev/null | head -20 || echo "No processes or lsof unavailable"
echo ""

# Check system memory pressure
echo "--- Memory Pressure ---"
cat /proc/meminfo | grep -E "MemTotal|MemFree|MemAvailable|Locked|Shmem|HugePages"
echo ""

# Check for kernel messages about CXI/GPU
echo "--- Recent Kernel Messages (if accessible) ---"
dmesg -T 2>/dev/null | tail -50 | grep -iE "cxi|gpu|ze|level.zero|i915" || echo "dmesg not accessible or no relevant messages"
echo ""

echo "=== Recommendations ==="
echo "If you see high map_fail_count or stale LNI entries:"
echo "  1. Check for zombie processes: ps aux | grep -E 'ishmem|shmem|mpi'"
echo "  2. Consider reloading CXI module (requires root): modprobe -r cxi_user cxi_core && modprobe cxi_core cxi_user"
echo "  3. Check if other users/jobs are using CXI/GPU resources"
echo ""
echo "If intermittent failures occur:"
echo "  1. Run monitor repeatedly: watch -n 5 ./check_cxi_resources.sh"
echo "  2. Correlate failures with system load or other job activity"
echo "  3. Try smaller buffer sizes: ./check_cxi_gpu_mapping 10 128 100"
