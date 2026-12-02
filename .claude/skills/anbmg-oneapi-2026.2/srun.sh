#!/usr/bin/env bash
# Like anbmg-default/srun.sh, but with oneAPI 2026.2. Usage: srun.sh <command> [args...]
# Env: SLURM_TIME (minutes, default 60), SRUN_ARGS (extra srun options)
set -eo pipefail
D=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
source "$D/oneapi.sh"
exec "$D/../anbmg-default/srun.sh" "$@"
