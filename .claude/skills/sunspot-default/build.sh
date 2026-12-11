#!/usr/bin/env bash
# Configure and build Intel SHMEM (unit/perf tests + examples) against the Sunspot default MPICH.
# Usage: build.sh [extra cmake -D args...]
# Outside a PBS job it runs on a compute node through qrun.sh (non-interactive job, 30 min default
# walltime, PBS_WALLTIME to change). BUILD_ON_COMPUTE=0 builds on the current (login) node instead.
# Env: ISHMEM_SRC, ISHMEM_BUILD, ISHMEM_INSTALL, ISHMEM_AOT_DEVICE_TYPES (default xe-hpc), JOBS,
#      BUILD_UNIT_TESTS (default ON; OFF skips the unit tests for a faster build),
#      RUNTIME (mpi (default); sos: bundled SOS, needs a branch with third_party/sos;
#               SOS_PROVIDER (default cxi), SOS_MPI, SOS_FLAGS, SOS_FLAGS_EXTRA as in florence-default)
set -eo pipefail

SELF=$(readlink -f "${BASH_SOURCE[0]}")
if [[ ${BUILD_ON_COMPUTE:-1} == 1 && -z ${PBS_JOBID:-} ]]; then
    exec "$(dirname "$SELF")/qrun.sh" "$SELF" "$@"
fi

WORKSPACE_ROOT=${WORKSPACE_ROOT:-"$HOME/shmem-workspace"}
ISHMEM_SRC=${ISHMEM_SRC:-"$WORKSPACE_ROOT/repos/ishmem"}
ISHMEM_BUILD=${ISHMEM_BUILD:-"$WORKSPACE_ROOT/build/ishmem-sunspot"}
ISHMEM_INSTALL=${ISHMEM_INSTALL:-"$WORKSPACE_ROOT/install/ishmem-sunspot"}
ISHMEM_AOT_DEVICE_TYPES=${ISHMEM_AOT_DEVICE_TYPES:-"xe-hpc"}
# PBS sets OMP_NUM_THREADS=ncpus (1), which makes plain `nproc` print 1.
JOBS=${JOBS:-$(env -u OMP_NUM_THREADS nproc)}
BUILD_UNIT_TESTS=${BUILD_UNIT_TESTS:-ON}
RUNTIME=${RUNTIME:-mpi}

if [[ ! -f "$ISHMEM_SRC/CMakeLists.txt" ]]; then
    echo "ERROR: ishmem source not found at $ISHMEM_SRC" >&2
    exit 1
fi

source "$(dirname "$SELF")/env.sh"
[[ -n ${MPI_ROOT:-} ]] || { echo "ERROR: MPI_ROOT not set (mpich module not loaded?)" >&2; exit 1; }

case "$RUNTIME" in
    mpi) RUNTIME_ARGS=(-DENABLE_MPI=ON -DMPI_DIR="$MPI_ROOT" -DISHMEM_DEFAULT_RUNTIME=mpi -DENABLE_OPENSHMEM=OFF) ;;
    sos)
        if [[ ! -f "$ISHMEM_SRC/third_party/sos/autogen.sh" ]]; then
            echo "ERROR: $ISHMEM_SRC/third_party/sos missing; run" >&2
            echo "  git -C $ISHMEM_SRC submodule update --init third_party/sos" >&2
            exit 1
        fi
        RUNTIME_ARGS=(-DENABLE_OPENSHMEM=ON -DISHMEM_SOS=bundled
                      -DISHMEM_SOS_PROVIDER="${SOS_PROVIDER:-cxi}"
                      -DISHMEM_SOS_CONFIGURE_FLAGS="${SOS_FLAGS:-}"
                      -DISHMEM_SOS_CONFIGURE_FLAGS_EXTRA="${SOS_FLAGS_EXTRA:-}")
        if [[ ${SOS_MPI:-ON} == OFF ]]; then
            RUNTIME_ARGS+=(-DENABLE_MPI=OFF)
        else
            RUNTIME_ARGS+=(-DENABLE_MPI=ON -DMPI_DIR="$MPI_ROOT")
        fi
        ;;
    *)   echo "ERROR: RUNTIME must be mpi or sos, got '$RUNTIME'" >&2; exit 1 ;;
esac

mkdir -p "$ISHMEM_BUILD"
cmake -S "$ISHMEM_SRC" -B "$ISHMEM_BUILD" \
    -DCMAKE_C_COMPILER=icx \
    -DCMAKE_CXX_COMPILER=icpx \
    -DCMAKE_BUILD_TYPE=RelWithDebInfo \
    -DCMAKE_CXX_EXTENSIONS=OFF \
    -DCMAKE_INSTALL_PREFIX="$ISHMEM_INSTALL" \
    "${RUNTIME_ARGS[@]}" \
    -DBUILD_UNIT_TESTS="$BUILD_UNIT_TESTS" \
    -DBUILD_PERF_TESTS=ON \
    -DBUILD_EXAMPLES=ON \
    -DCTEST_LAUNCHER=mpi \
    -DENABLE_IBGDA=OFF \
    -DISHMEM_AOT_DEVICE_TYPES="$ISHMEM_AOT_DEVICE_TYPES" \
    "$@" 2>&1 | tee "$ISHMEM_BUILD/configure.log"
cmake --build "$ISHMEM_BUILD" -j "$JOBS" 2>&1 | tee "$ISHMEM_BUILD/build.log"
cmake --install "$ISHMEM_BUILD" 2>&1 | tee "$ISHMEM_BUILD/install.log"
