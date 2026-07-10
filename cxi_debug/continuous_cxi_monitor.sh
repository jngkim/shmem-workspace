#!/bin/bash
# Continuous monitoring of CXI GPU mapping health
# Logs results with timestamps to help identify patterns

LOGFILE="${1:-cxi_health.log}"
INTERVAL=${2:-60}  # seconds between tests
TESTS_PER_RUN=${3:-3}
BUFFER_SIZE=${4:-512}  # MB

cd "$(dirname "$0")"

# Source environment
source config.sh 2>/dev/null || true
export EnableImplicitScaling=0
export NEOReadDebugKeys=1
export FI_CXI_FORCE_ZE_HMEM_SUPPORT=1

echo "Starting CXI GPU mapping continuous monitor"
echo "Log file: $LOGFILE"
echo "Interval: ${INTERVAL}s, Tests per run: ${TESTS_PER_RUN}, Buffer: ${BUFFER_SIZE} MB"
echo "Press Ctrl+C to stop"
echo ""

# Initialize log file
echo "=== CXI GPU Mapping Health Monitor ===" > "$LOGFILE"
echo "Started: $(date)" >> "$LOGFILE"
echo "Hostname: $(hostname)" >> "$LOGFILE"
echo "Interval: ${INTERVAL}s, Tests: ${TESTS_PER_RUN}, Buffer: ${BUFFER_SIZE} MB" >> "$LOGFILE"
echo "" >> "$LOGFILE"

iteration=0
total_tests=0
total_failures=0

while true; do
    iteration=$((iteration + 1))
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')

    echo -n "[$timestamp] Run #$iteration: Testing... "

    # Run the test and capture result
    output=$(./check_cxi_gpu_mapping ${TESTS_PER_RUN} ${BUFFER_SIZE} 0 2>&1)
    result=$?

    # Parse results
    passed=$(echo "$output" | grep "Passed:" | awk '{print $2}')
    failed=$(echo "$output" | grep "Failed:" | awk '{print $2}')

    total_tests=$((total_tests + TESTS_PER_RUN))
    total_failures=$((total_failures + failed))

    # Log to file
    echo "[$timestamp] Run #$iteration" >> "$LOGFILE"
    echo "  Passed: $passed, Failed: $failed" >> "$LOGFILE"

    # Display status
    if [ $result -eq 0 ]; then
        echo "✓ HEALTHY (all $TESTS_PER_RUN tests passed)"
        echo "  Status: HEALTHY" >> "$LOGFILE"
    elif [ $result -eq 1 ]; then
        echo "⚠ INTERMITTENT ($failed/$TESTS_PER_RUN failed)"
        echo "  Status: INTERMITTENT" >> "$LOGFILE"
        # Log details of failures
        echo "$output" | grep "FAIL" >> "$LOGFILE"
    else
        echo "✗ BROKEN (all $TESTS_PER_RUN tests failed)"
        echo "  Status: BROKEN" >> "$LOGFILE"
    fi

    # Log system state on failure
    if [ $result -ne 0 ]; then
        echo "  System state at failure:" >> "$LOGFILE"
        echo "    Load: $(uptime | awk -F'load average:' '{print $2}')" >> "$LOGFILE"
        echo "    Memory: $(free -h | grep Mem | awk '{print $3 "/" $2}')" >> "$LOGFILE"
        echo "    GPU procs: $(lsof /dev/dri/* 2>/dev/null | wc -l) processes" >> "$LOGFILE"
        echo "    CXI procs: $(lsof /dev/cxi* 2>/dev/null | wc -l) processes" >> "$LOGFILE"
    fi

    echo "" >> "$LOGFILE"

    # Show running statistics
    if [ $total_tests -gt 0 ]; then
        success_rate=$(( (total_tests - total_failures) * 100 / total_tests ))
        echo "   Overall: $((total_tests - total_failures))/$total_tests passed (${success_rate}%)"
    fi

    sleep $INTERVAL
done
