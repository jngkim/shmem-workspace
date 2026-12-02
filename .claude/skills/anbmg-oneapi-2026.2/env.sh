#!/usr/bin/env bash
# anbmg environment with oneAPI 2026.2 instead of 2026.0. Source it inside a Slurm job:
#   source ~/shmem-workspace/.claude/skills/anbmg-oneapi-2026.2/env.sh
# Sets ONEAPI_VARS/ONEAPI_FORCE and reuses anbmg-default/env.sh for the GPU runtime and BMG settings.
_ANBMG_2026_2_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
source "$_ANBMG_2026_2_DIR/oneapi.sh"
source "$_ANBMG_2026_2_DIR/../anbmg-default/env.sh"
case "${I_MPI_ROOT:-}" in
    "$ONEAPI_ROOT_2026_2"*) ;;
    *) echo "WARNING: I_MPI_ROOT='${I_MPI_ROOT:-}' is not under $ONEAPI_ROOT_2026_2" >&2 ;;
esac
unset _ANBMG_2026_2_DIR
