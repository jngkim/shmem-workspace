#!/usr/bin/env bash
# Run the ishmem unit suite as two concurrent ctest halves, one per socket (socket.sh), on one node:
# socket 0 runs tests 1,3,5,... and socket 1 runs 2,4,6,... (each PE on its own card).
#   unit-sockets.sh [extra ctest args, e.g. -R put_nbi]
# Must run inside a job: qrun.sh .../unit-sockets.sh   (or PBS_JOB=<held job> qrun.sh ...)
# Env: SUNSPOT_LAUNCHER=hydra for PMI-1 simple builds (MPI OFF), see socket.sh,
#      ISHMEM_BUILD (default ~/shmem-workspace/build/ishmem-sunspot), UNIT_TIMEOUT (default 120 s),
#      OUT (log dir, default ~/shmem-workspace/results/unit-sockets/<date-time>)
# Output: $OUT/socket{0,1}.log (ctest --output-on-failure) and $OUT/socket{0,1}.xml (JUnit).
set -o pipefail
DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
B=${ISHMEM_BUILD:-$HOME/shmem-workspace/build/ishmem-sunspot}
OUT=${OUT:-$HOME/shmem-workspace/results/unit-sockets/$(date +%Y%m%d-%H%M%S)}
mkdir -p "$OUT"
# Build-only variables (forwarded by qrun.sh) make ishmem warn "not a supported variable" at init.
unset ISHMEM_SRC ISHMEM_BUILD ISHMEM_INSTALL ISHMEM_AOT_DEVICE_TYPES
echo "unit-sockets: $(hostname) build $B logs $OUT"
pids=()
for s in 0 1; do
    "$DIR/socket.sh" $s ctest --test-dir "$B/test/unit" -I $((s + 1)),,2 --timeout "${UNIT_TIMEOUT:-120}" \
        --output-on-failure --output-junit "$OUT/socket$s.xml" "$@" > "$OUT/socket$s.log" 2>&1 &
    pids+=($!)
done
rc=0
for s in 0 1; do
    wait ${pids[$s]} || rc=1
    echo "=== socket $s ==="
    grep -E '% tests passed|^\s+[0-9]+ - |Total Test time' "$OUT/socket$s.log"
done
exit $rc
