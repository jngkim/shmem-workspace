#!/usr/bin/env bash
# Toolchain/runtime environment for building and running Intel SHMEM on Sunspot
# (PBS Pro; compute nodes have 6x PVC = 12 tiles, Slingshot/CXI). Source it on the login node
# (builds) or inside a PBS job / ssh session on the compute node (tests):
#   source ~/shmem-workspace/.claude/skills/sunspot-default/env.sh
# Uses the Sunspot default modules ($LMOD_SYSTEM_DEFAULT_MODULES: oneapi/release/2026.1.0,
# mpich/prd/5.0.0.aurora_test.*, libfabric/2.7.0, cray-pals/1.9.2, cray-libpals/1.9.2) plus cmake.
# Env: MODULE_RESET (default 1: `module reset` to the system defaults; 0 keeps the current modules)

if ! command -v module >/dev/null 2>&1; then
    source /usr/share/lmod/lmod/init/bash
fi
if [[ ${MODULE_RESET:-1} != 0 ]]; then
    module reset >/dev/null 2>&1
fi
module load cmake >/dev/null 2>&1

# The mpich module (built with libfabric 2.3.1) also prepends /opt/cray/libfabric/2.3.1/lib{,64}.
# Keep only the libfabric of the loaded libfabric module on the search paths.
_ofi_ver=$(module -t list 2>&1 | sed -n 's|^libfabric/||p' | head -1)
if [[ -n $_ofi_ver ]]; then
    for _v in LD_LIBRARY_PATH LIBRARY_PATH PATH PKG_CONFIG_PATH MANPATH CPATH; do
        [[ -n ${!_v:-} ]] || continue
        printf -v "$_v" '%s' "$(tr ':' '\n' <<<"${!_v}" | awk -v keep="/opt/cray/libfabric/$_ofi_ver" \
            'index($0, "/opt/cray/libfabric/") != 1 || $0 == keep || index($0, keep "/") == 1' | paste -sd:)"
        export "$_v"
    done
fi
unset _ofi_ver _v

export CLUSTER=sunspot

# PVC runtime settings: expose the 12 tiles as 12 flat devices, one PE per tile.
export ZE_FLAT_DEVICE_HIERARCHY=FLAT
export ZE_ENABLE_PCI_ID_DEVICE_MAPPING=1
export EnableImplicitScaling=0
export NEOReadDebugKeys=1

# MPI runtime over the default MPICH (dlopen()ed as libmpi.so from LD_LIBRARY_PATH).
export ISHMEM_RUNTIME=${ISHMEM_RUNTIME:-MPI}
export ISHMEM_MPI_LIB_NAME=${ISHMEM_MPI_LIB_NAME:-${MPI_ROOT:+$MPI_ROOT/lib/}libmpi.so}

export PATH=${ISHMEM_SRC:-$HOME/shmem-workspace/repos/ishmem}/scripts:$PATH
