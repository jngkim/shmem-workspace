#!/bin/bash
# IMB-MPI1-GPU PingPong (2 ranks, device buffers) on Intel MPI -> libfabric -> UCX; env/pinning from env.sh.
# Env: everything env.sh takes, plus OUT (log file), MSGLOG (0:22), ITER (1000), BUF (-mem_alloc_type device), T (300)
source $HOME/shmem-workspace/.claude/skills/impi-ucx/env.sh
OUT=${OUT:-$WS/ucx-results/imb-gpu-pingpong.log}; mkdir -p $(dirname $OUT)
export I_MPI_DEBUG=${I_MPI_DEBUG:-5} UCX_LOG_LEVEL=${UCX_LOG_LEVEL:-info}
OLD=$(stuck)
{ echo "# $(ucx_env_desc) $(date -u +%FT%TZ)"
  timeout -k 10 ${T:-300} bash -c "$(declare -f launch); $(declare -p nic); launch IMB-MPI1-GPU PingPong -msglog ${MSGLOG:-0:22} -iter ${ITER:-1000} ${BUF:--mem_alloc_type device}"
  echo "# rc=$?"; } > $OUT 2>&1
NEW=$(stuck); [ "$NEW" != "$OLD" ] && echo "WARNING: new D-state procs: $NEW"
tail -1 $OUT
