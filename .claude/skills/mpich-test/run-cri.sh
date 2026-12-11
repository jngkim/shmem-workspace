#!/bin/bash
# run-cri.sh <label> <ishmem build dir> examples|unit|perf [ctest args...]
# Run ishmem over MPICH on CRI (hq-cri-d32-c) with IBGDA on and GPU IPC off, in a clean env (no
# Intel MPI). Results go to $RESULTS/<label> (default ~/shmem-workspace/mpich-cri-results/runs).
# Env: ISHMRUN_GPUS (default 6,7), ISHMRUN_NICS (default mlx5_<gpu>), NUMA_NODE (default 1),
#      FI_PROVIDER (default verbs, from env.sh), TIMEOUT (per example / per test),
#      MPICH_INSTALL (default install/mpich), I_SHMEM_SRC (for scripts/ishmrun), KMD_MIG=1 to set UseKmdMigration=1, EXTRA="VAR=val ..."
#      SOCKET=0|1: run through socket.sh (all PEs on that socket's CPUs/memory/GPUs/NICs; CRI_DEVS,
#      CRI_NICS override; ISHMRUN_GPUS/NICS/NUMA_NODE are then ignored)
# After the run, new D-state processes (uverbs_dmabuf_fd_destroy_uobj) go to <label>/stuck.txt.
[ -z "$CLEAN_ENV" ] && exec env -i HOME=$HOME USER=$USER PATH=/usr/local/bin:/usr/bin:/bin TERM=dumb \
    CLEAN_ENV=1 MPICH_INSTALL="$MPICH_INSTALL" SOCKET="$SOCKET" CRI_DEVS="$CRI_DEVS" CRI_NICS="$CRI_NICS" CRI_BIND_VERBOSE="$CRI_BIND_VERBOSE" FI_PROVIDER="$FI_PROVIDER" ISHMRUN_GPUS="$ISHMRUN_GPUS" ISHMRUN_NICS="$ISHMRUN_NICS" \
    NUMA_NODE="$NUMA_NODE" KMD_MIG="$KMD_MIG" EXTRA="$EXTRA" TIMEOUT="$TIMEOUT" \
    I_SHMEM_SRC="$I_SHMEM_SRC" RESULTS="$RESULTS" bash "$0" "$@"
[ $# -ge 3 ] || { sed -n 2,8p "$0"; exit 2; }
L=$1 B=$2 MODE=$3; shift 3
WS=$HOME/shmem-workspace
OUT=${RESULTS:-$WS/mpich-cri-results/runs}/$L; mkdir -p "$OUT"
source "$WS/.claude/skills/mpich-test/env.sh"
[ "$KMD_MIG" = 1 ] && export UseKmdMigration=1
export ISHMEM_IB_ENABLE_IBGDA=1 ISHMEM_ENABLE_GPU_IPC=0
export ISHMRUN_GPUS=${ISHMRUN_GPUS:-6,7}
export ISHMRUN_NICS=${ISHMRUN_NICS:-$(echo "$ISHMRUN_GPUS" | sed -E 's/([0-9]+)/mlx5_\1/g')}
[ -n "$EXTRA" ] && export $EXTRA
if [ -n "$SOCKET" ] && [ -z "$CRI_SOCKET" ]; then
    unset ISHMRUN_GPUS ISHMRUN_NICS
    exec "$WS/.claude/skills/mpich-test/socket.sh" "$SOCKET" bash "$0" "$L" "$B" "$MODE" "$@"
fi
ISHMRUN=${I_SHMEM_SRC:-$WS/repos/ishmem}/scripts/ishmrun
env | sort > "$OUT/env.txt"
stuck() { ps -eLo user,pid,stat | awk -v u="$USER" '$1==u && $3 ~ /D/ {print $2}' | sort -u; }
PRE=$(stuck)
NUMA="numactl -N ${NUMA_NODE:-1} -m ${NUMA_NODE:-1}"
case $MODE in
examples)
    : > "$OUT/summary"
    for ex in 1_helloworld 2_get 3_library_apis 4_pi 5_pi_reduce 6_team_split_strided 7_uid; do
        [ -x "$B/examples/$ex" ] || continue
        rc=0
        if [ -n "$CRI_SOCKET" ]; then launch=(mpiexec -n 2 "$ISHMRUN" "$B/examples/$ex")   # socket shim
        else launch=(mpiexec -n 2 $NUMA "$ISHMRUN" -c "$B/examples/$ex"); fi
        timeout -k 10 ${TIMEOUT:-120} "${launch[@]}" \
            > "$OUT/$ex.log" 2>&1 || rc=$?
        printf '%-24s rc=%s\n' "$ex" "$rc" | tee -a "$OUT/summary"
    done ;;
unit|perf)
    # ctest's mpi_wrapper runs "mpirun -n N <src>/scripts/ishmrun <test>"; MPICH's mpirun is first on PATH
    if [ $MODE = unit ]; then dir=test/unit; args=(--timeout ${TIMEOUT:-90});
    else dir=test/performance; args=(-L perf --timeout ${TIMEOUT:-900}); fi
    ctest --test-dir "$B/$dir" "${args[@]}" -j1 --output-on-failure \
        --output-junit "$OUT/junit.xml" "$@" > "$OUT/ctest.log" 2>&1
    echo "ctest rc=$?" | tee -a "$OUT/summary"; tail -4 "$OUT/ctest.log" | tee -a "$OUT/summary" ;;
*) echo "unknown mode $MODE" >&2; exit 2 ;;
esac
new=$(comm -23 <(stuck) <(echo "$PRE"))
if [ -n "$new" ]; then sleep 15; new=$(comm -12 <(echo "$new") <(stuck)); fi
[ -n "$new" ] && { ps -o pid,stat,wchan:32,etime,args -p $(echo $new | tr ' ' ,) | tee "$OUT/stuck.txt"; echo "STUCK D-state procs" | tee -a "$OUT/summary"; }
exit 0
