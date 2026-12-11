#!/usr/bin/env bash
# Run a command (ctest, or `mpirun -n N ishmrun <exe>`) with every PE confined to one CPU socket and
# its local GPUs, one PE per distinct card (tile 0 of each card), so two runs can share a node.
#   socket.sh <0|1> <command> [args...]
# Sunspot node (verified 2026-11-08, ZE_FLAT_DEVICE_HIERARCHY=FLAT; FLAT devices 2k,2k+1 = card k):
#   socket 0: cards 0000:{18,42,6c}:00.0 = FLAT devices 0,2,4   NICs cxi0-3
#   socket 1: cards 0001:{18,42,6c}:00.0 = FLAT devices 6,8,10  NICs cxi4-7
# Mechanism: puts socket/mpirun (a shim) first on PATH; it replaces the `ishmrun` launcher with
# socket/bind.sh, which sets ZE_AFFINITY_MASK=<card tile> by PALS_LOCAL_RANKID, then runs
# `numactl -N <s> -m <s> ishmrun -n <exe>` (ishmrun still sets its GPU env, but does no binding).
# Env: SUNSPOT_LAUNCHER (pals | hydra, see below), SUNSPOT_HYDRA (mpiexec.hydra path),
#      SUNSPOT_DEVS overrides the device list (comma-separated FLAT ids, PE i gets the i-th).
# Run inside a job (qrun.sh / PBS_JOB=...), e.g.
#   qrun.sh bash -c 'socket.sh 0 ctest ... & socket.sh 1 ctest ... & wait'
set -eo pipefail
DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
case ${1:-} in
    0) DEFAULT_DEVS=0,2,4 ;;
    1) DEFAULT_DEVS=6,8,10 ;;
    *) echo "Usage: $0 <0|1> <command> [args...]" >&2; exit 2 ;;
esac
export SUNSPOT_SOCKET=$1; shift
export SUNSPOT_DEVS=${SUNSPOT_DEVS:-$DEFAULT_DEVS}
[[ -n ${CLUSTER:-} ]] || source "$DIR/env.sh"
# SUNSPOT_LAUNCHER=pals (default: PALS mpirun) or hydra (Intel MPI mpiexec.hydra -bootstrap fork, which
# provides the PMI-1 wire protocol (PMI_FD) that PMI-simple clients need; PALS only serves Cray PMI/PMIx)
case ${SUNSPOT_LAUNCHER:=pals} in
    pals)  export SUNSPOT_REAL_MPIRUN=${SUNSPOT_REAL_MPIRUN:-$(command -v mpirun)} ;;
    hydra) export SUNSPOT_REAL_MPIRUN=${SUNSPOT_HYDRA:-/opt/aurora/26.181.0/oneapi/mpi/2021.18/bin/mpiexec.hydra} ;;
    *) echo "socket.sh: SUNSPOT_LAUNCHER must be pals or hydra, got '$SUNSPOT_LAUNCHER'" >&2; exit 2 ;;
esac
export SUNSPOT_LAUNCHER
export PATH=$DIR/socket:$PATH
exec "$@"
