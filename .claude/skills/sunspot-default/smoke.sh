#!/usr/bin/env bash
# Smoke test: 1_helloworld with 2 and 12 PEs (default ishmrun binding), then 2 PEs on each socket
# at once (socket.sh, one card per PE). Run inside a job: qrun.sh .../smoke.sh
# Env: ISHMEM_BUILD (default ~/shmem-workspace/build/ishmem-sunspot),
#      ISHMEM_SRC (ishmrun comes from $ISHMEM_SRC/scripts, default ~/shmem-workspace/repos/ishmem)
set -o pipefail
DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
[[ -n ${CLUSTER:-} ]] || source "$DIR/env.sh"
B=${ISHMEM_BUILD:-$HOME/shmem-workspace/build/ishmem-sunspot}
RUN=${ISHMEM_SRC:-$HOME/shmem-workspace/repos/ishmem}/scripts/ishmrun
EXE=$B/examples/1_helloworld
# Build-only variables (forwarded by qrun.sh) make ishmem warn "not a supported variable" at init.
unset ISHMEM_SRC ISHMEM_BUILD ISHMEM_INSTALL ISHMEM_AOT_DEVICE_TYPES
echo "smoke: $(hostname) $EXE"
rc=0
for n in 2 12; do
    timeout 120 mpirun -n $n "$RUN" "$EXE"; r=$?
    echo "### smoke $n PEs default binding: rc=$r"; (( r == 0 )) || rc=1
done
for s in 0 1; do
    SUNSPOT_BIND_VERBOSE=1 timeout 120 "$DIR/socket.sh" $s mpirun -n 2 "$RUN" "$EXE" > /tmp/smoke.s$s.$$ 2>&1 &
    pids[$s]=$!
done
for s in 0 1; do
    wait ${pids[$s]}; r=$?
    cat /tmp/smoke.s$s.$$; rm -f /tmp/smoke.s$s.$$
    echo "### smoke 2 PEs socket $s: rc=$r"; (( r == 0 )) || rc=1
done
exit $rc
