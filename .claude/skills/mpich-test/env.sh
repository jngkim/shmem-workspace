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

if [[ $(hostname -s) == anbmg* ]]; then
    # anbmg (BMG, Arc Pro B60): oneAPI 2026.2 has a unified layout (one bin/, lib/, include/ for
    # every component, Intel MPI included), so there are no per-component vars.sh to source.
    # Load the anbmg-oneapi-2026.2 environment (oneAPI 2026.2, the PPA Level Zero runtime, the BMG
    # settings such as ISHMEM_ENABLE_DEVICE_ATOMICS=0), then take Intel MPI back out.
    _ws=${WORKSPACE_ROOT:-$HOME/shmem-workspace}
    source "$_ws/.claude/skills/anbmg-oneapi-2026.2/oneapi.sh"
    source "$_ws/.claude/skills/anbmg-default/env.sh" >/dev/null 2>&1
    _oneapi=${ONEAPI_ROOT_2026_2:-/home/sys_shmem/intel/oneapi/2026.2}
    # <oneapi>/include holds Intel MPI's mpi.h. On CPATH it would hide ISHMEMY-499 (the bug only
    # shows when mpi.h is not on the compiler's default path), so drop it from the include paths.
    for _v in CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH; do
        _p=$(printf '%s' "${!_v:-}" | tr ':' '\n' | grep -vxF "$_oneapi/include" | paste -sd: -)
        if [[ -n $_p ]]; then export "$_v=$_p"; else unset "$_v"; fi
    done
    # MPICH's --with-libfabric=<prefix> adds <prefix>/include, which for the oneAPI root would put
    # Intel MPI's headers on MPICH's include path too. Use a libfabric-only prefix of symlinks into
    # oneAPI 2026.2 (libfabric 2.6.13): include/rdma and lib/libfabric.so*. oneapi-vars.sh already
    # exports LIBFABRIC_ROOT=<oneapi root>, so set it unconditionally (override: MPICH_LIBFABRIC_PREFIX).
    export LIBFABRIC_ROOT=${MPICH_LIBFABRIC_PREFIX:-$_ws/install/libfabric-oneapi-2026.2}
    if [[ ! -e $LIBFABRIC_ROOT/include/rdma/fabric.h ]]; then
        mkdir -p "$LIBFABRIC_ROOT/include" "$LIBFABRIC_ROOT/lib"
        ln -sfn "$_oneapi/include/rdma" "$LIBFABRIC_ROOT/include/rdma"
        for _f in "$_oneapi"/lib/libfabric.so*; do ln -sfn "$_f" "$LIBFABRIC_ROOT/lib/"; done
    fi
    # libfabric provider for MPICH's ch4:ofi netmod. By default MPICH ranks ucx and mlx first on
    # anbmg, and every example then aborts or segfaults inside libucs (2026-12-02, job 43697).
    # verbs is what CI's bmg-mpi config uses.
    export FI_PROVIDER=${FI_PROVIDER:-verbs}
    # MPICH's MPL dlopen()s "libze_loader.so" (unversioned; gpu_mem_hook_init in mpl_gpu_ze.c)
    # while libmpi links libze_loader.so.1. The PPA runtime ships only libze_loader.so.1, so the
    # dlopen falls through to the system /lib/x86_64-linux-gnu/libze_loader.so: a second Level Zero
    # loader in the process. Both tear down at exit and the process segfaults in
    # loader::context_t::~context_t -> dlclose (every MPI program, with or without ishmem;
    # MPIR_CVAR_ENABLE_GPU=0 avoids it). Put an unversioned link to the PPA loader first.
    _ze=$(for _d in ${LD_LIBRARY_PATH//:/ }; do
              [[ -e $_d/libze_loader.so.1 ]] && { echo "$_d/libze_loader.so.1"; break; }; done)
    if [[ -n $_ze ]]; then
        _zl=$_ws/install/ze-loader-link
        mkdir -p "$_zl" && ln -sfn "$_ze" "$_zl/libze_loader.so"
        export LD_LIBRARY_PATH="$_zl:$LD_LIBRARY_PATH"
    fi
    export MPICH_BUILD=${MPICH_BUILD:-$_ws/build/mpich-bmg}
    export I_SHMEM_AOT_DEVICE_TYPES=${I_SHMEM_AOT_DEVICE_TYPES:-xe2}
    export GPUS=${GPUS:-0,1}
    unset _ws _v _p _f _ze _zl _d
else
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

    if [[ $(hostname -s) == hq-cri* ]]; then
        # CRI (0x674f): see SKILL.md section 6. libfabric's mlx provider fails MPICH's
        # fi_getinfo (-61) and the default falls back to sockets; verbs (verbs;ofi_rxm) and shm work.
        export FI_PROVIDER=${FI_PROVIDER:-verbs}
        export MPICH_BUILD=${MPICH_BUILD:-$HOME/shmem-workspace/build/mpich-cri}
        export I_SHMEM_AOT_DEVICE_TYPES=${I_SHMEM_AOT_DEVICE_TYPES:-0x674f}
        export GPUS=${GPUS:-6,7}
        # CRI runtime settings from ~/setup-env.sh, minus the Intel MPI ones. UseKmdMigration=1 is
        # left out: it hangs GPU writes to shared USM on GPUs 5-7.
        export ZE_ENABLE_PCI_ID_DEVICE_MAPPING=1 NEOReadDebugKeys=1 RenderCompressedBuffersEnabled=0
        export ISHMEM_ENABLE_DEVICE_ATOMICS=${ISHMEM_ENABLE_DEVICE_ATOMICS:-0}
    fi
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

# A shell that already ran oneAPI setvars.sh keeps Intel MPI on the include and library paths;
# that hides ISHMEMY-499 and can mix Intel MPI headers into MPICH. Use a clean env (env -i).
for _v in PATH LD_LIBRARY_PATH CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH; do
    if printf '%s' "${!_v:-}" | tr ':' '\n' | grep -qE '/mpi/[0-9]|/intel/mpi|impi'; then
        printf 'mpich-test env.sh: WARNING: %s has Intel MPI entries; run in a clean env, e.g.\n  env -i HOME=$HOME USER=$USER PATH=/usr/local/bin:/usr/bin:/bin bash ...\n' "$_v" >&2
    fi
done

unset _oneapi _c _v
set -- "${_env_args[@]}"
unset _env_args
