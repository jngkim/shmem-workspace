#!/bin/bash
# ishmem examples (2 PEs) on Intel MPI -> libfabric -> UCX -> Level Zero; env/pinning from env.sh.
# Captures ISHMEM_DEBUG=1, I_MPI_DEBUG=5, UCX_LOG_LEVEL=info per example.
# Env: everything env.sh takes, plus OUT, B (build/ishmem-ucx), T (timeout 180), EXAMPLES.
# ~/setup-env.sh is NOT sourced (its UseKmdMigration=1 hangs shared USM on some GPUs).
source $HOME/shmem-workspace/.claude/skills/impi-ucx/env.sh
B=${B:-$WS/build/ishmem-ucx}
OUT=${OUT:-$WS/ucx-results/ishmem-smoke-$UCX_FLAVOR}; mkdir -p $OUT; : > $OUT/status
T=${T:-180}
export I_MPI_DEBUG=5 UCX_LOG_LEVEL=info
export ISHMEM_RUNTIME=MPI ISHMEM_DEBUG=1 ISHMEM_IB_ENABLE_IBGDA=1 ISHMEM_ENABLE_GPU_IPC=0

log() { echo "$* $(date -u +%T)" | tee -a $OUT/status; }
OLD=$(stuck)
log "start $(ucx_env_desc) I_MPI_ROOT=$I_MPI_ROOT stuck-before: $OLD"
cd $B/examples
for ex in ${EXAMPLES:-1_helloworld 2_get 3_library_apis 4_pi 5_pi_reduce 6_team_split_strided}; do
    timeout -k 10 $T bash -c "$(declare -f launch); $(declare -p nic); launch ./$ex" > $OUT/$ex.log 2>&1; rc=$?
    r=PASS; [ $rc -eq 124 ] && r=TIMEOUT; [ $rc -ne 0 ] && [ $rc -ne 124 ] && r="FAIL(rc=$rc)"
    log "$ex: $r"
    NEW=$(stuck); [ "$NEW" != "$OLD" ] && { log "ABORT: D-state procs: $NEW"; exit 1; }
    [ $ex = 1_helloworld ] && [ $rc -ne 0 ] && { log "smoke failed, stopping"; exit 1; }
done
log done
