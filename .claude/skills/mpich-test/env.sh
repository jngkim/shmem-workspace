#!/usr/bin/env bash
# Toolchain/runtime environment for building and running Intel SHMEM against MPICH. Source it:
#   source ~/shmem-workspace/.claude/skills/mpich-test/env.sh
# Env: MPICH_INSTALL (default ~/shmem-workspace/install/mpich),
#      LIBFABRIC_ENV (libfabric vars.sh; default /opt/intel/oneapi/libfabric/latest, 2.6 with oneAPI 2026.2),
#      AGAMA_SETUP (GPU runtime setup script sourced last; set empty to skip)
#
# Only the oneAPI compiler components are sourced, never the full setvars.sh: that would put
# Intel MPI (I_MPI_ROOT, its mpiexec and libmpi.so) ahead of MPICH.

_env_args=("$@")
set --

_oneapi=/opt/intel/oneapi
for _c in umf tcm compiler dpl; do
    # compiler/vars.sh always warns about UMF when sourced directly; UMF is sourced first
    source "$_oneapi/$_c/latest/env/vars.sh" >/dev/null 2>&1
done
source "${LIBFABRIC_ENV:-$_oneapi/libfabric/latest/env/vars.sh}" >/dev/null

if [[ $(hostname -s) == tpi-dnp03 ]]; then
    AGAMA_SETUP=${AGAMA_SETUP-/mnt/data0/nfs/pdx/home/jeongnim/share/agama-ppa/38308/setup-env.sh}
fi
if [[ -n ${AGAMA_SETUP:-} ]]; then
    source "$AGAMA_SETUP" >/dev/null
fi

export MPICH_INSTALL=${MPICH_INSTALL:-$HOME/shmem-workspace/install/mpich}
unset I_MPI_ROOT
export MPI_HOME="$MPICH_INSTALL"
export PATH="$MPICH_INSTALL/bin:$PATH"
export LD_LIBRARY_PATH="$MPICH_INSTALL/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export PKG_CONFIG_PATH="$MPICH_INSTALL/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

# ishmem dlopens the MPI library at run time (ISHMEM_MPI_LIB_NAME, default "libmpi.so"); pin it to
# MPICH's so that no other libmpi.so on the loader path is picked up.
export ISHMEM_RUNTIME=${ISHMEM_RUNTIME:-MPI}
export ISHMEM_MPI_LIB_NAME=${ISHMEM_MPI_LIB_NAME:-$MPICH_INSTALL/lib/libmpi.so}

# One device per tile; GPU indices (ISHMRUN_GPUS, ZE_AFFINITY_MASK) count tiles, not cards.
export ZE_FLAT_DEVICE_HIERARCHY=${ZE_FLAT_DEVICE_HIERARCHY:-FLAT}

unset _oneapi _c
set -- "${_env_args[@]}"
unset _env_args
