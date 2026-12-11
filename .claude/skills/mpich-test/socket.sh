#!/usr/bin/env bash
# Run a command (ctest, or `mpirun -n N ishmrun <exe>`) with every PE confined to one CPU socket of CRI
# (hq-cri-d32-c) and to GPUs/NICs local to it, so no rank touches the other socket's CPUs or memory.
#   socket.sh <0|1> <command> [args...]
# CRI topology (sysfs numa_node, 2026-12-11; ZE_FLAT_DEVICE_HIERARCHY=FLAT, one device per card):
#   socket 0: GPUs 0-3 = 0000:{1a,1e,3a,3f}:00.0   NICs mlx5_0..3 (0000:20, 0000:3c)
#   socket 1: GPUs 4-7 = 0000:{9a,9e,ba,be}:00.0   NICs mlx5_4..7 (0000:a0, 0000:c0)
# Mechanism (as sunspot-default/socket.sh): socket/mpirun (shim) goes first on PATH; it rewrites
# `mpirun|mpiexec -n N [ishmrun [opts]] exe args` (also what ctest's scripts/ctest/mpi_wrapper runs) into
# `<real mpiexec> -n N socket/bind.sh exe args`. bind.sh runs `numactl -N s -m s ishmrun -c exe`:
# ishmrun binds GPU/NIC per local rank from ISHMRUN_GPUS/ISHMRUN_NICS, its own CPU binding is off
# (it splits ranks across sockets). ishmem pins its proxy thread to a core of the GPU's NUMA node.
# Env: CRI_DEVS (default 0,2 | 4,6), CRI_NICS (default mlx5_<dev>), CRI_BIND_VERBOSE=1 prints each binding.
# Use after env.sh (MPICH's mpiexec first on PATH).
set -eo pipefail
DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
case ${1:-} in
    0) d=0,2 ;;
    1) d=4,6 ;;
    *) echo "Usage: $0 <0|1> <command> [args...]" >&2; exit 2 ;;
esac
export CRI_SOCKET=$1; shift
export CRI_DEVS=${CRI_DEVS:-$d}
export CRI_NICS=${CRI_NICS:-$(sed -E 's/([0-9]+)/mlx5_\1/g' <<< "$CRI_DEVS")}
for g in ${CRI_DEVS//,/ }; do
    n=$(cat /sys/class/drm/renderD$((128 + g))/device/numa_node 2>/dev/null || echo ?)
    [ "$n" = "$CRI_SOCKET" ] || { echo "socket.sh: GPU $g is on NUMA $n, not $CRI_SOCKET" >&2; exit 2; }
done
for nic in ${CRI_NICS//,/ }; do
    n=$(cat /sys/class/infiniband/$nic/device/numa_node 2>/dev/null || echo ?)
    [ "$n" = "$CRI_SOCKET" ] || { echo "socket.sh: $nic is on NUMA $n, not $CRI_SOCKET" >&2; exit 2; }
done
export ISHMRUN_GPUS=$CRI_DEVS ISHMRUN_NICS=$CRI_NICS
export CRI_REAL_MPIEXEC=${CRI_REAL_MPIEXEC:-$(command -v mpiexec)}
export PATH=$DIR/socket:$PATH
exec "$@"
