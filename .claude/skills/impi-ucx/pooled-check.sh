#!/bin/bash
# Build (once) and run pooled_check (byte-verified GPU-direct MPI on small pooled device buffers), 2 ranks.
# Env: everything env.sh takes, plus OUT (log file), BIN (build/pooled_check/pooled_check), T (300)
source $HOME/shmem-workspace/.claude/skills/impi-ucx/env.sh
S=$WS/.claude/skills/impi-ucx
BIN=${BIN:-$WS/build/pooled_check/pooled_check}
OUT=${OUT:-$WS/ucx-results/pooled-check.log}; mkdir -p $(dirname $OUT) $(dirname $BIN)
[ -x $BIN ] || mpiicpx -fsycl -fsycl-targets=spir64_gen -Xs '-device 0x674f' -O2 $S/pooled_check.cpp -o $BIN || exit 1
OLD=$(stuck)
{ echo "# $(ucx_env_desc) $(date -u +%FT%TZ)"
  timeout -k 10 ${T:-300} bash -c "$(declare -f launch); $(declare -p nic); launch $BIN"
  echo "# rc=$?"; } > $OUT 2>&1
NEW=$(stuck); [ "$NEW" != "$OLD" ] && echo "WARNING: new D-state procs: $NEW"
grep -E 'pooled_check:|MISMATCH' $OUT | head -5; tail -1 $OUT
