#!/usr/bin/env bash
# Build Intel SHMEM with MPICH as the MPI runtime (ISHMEMY-499) and run the examples.
# Usage: build-ishmem-mpich.sh [extra cmake -D args...]
# Env: I_SHMEM_SRC, I_SHMEM_BUILD, I_SHMEM_INSTALL, MPICH_INSTALL, JOBS,
#      I_SHMEM_AOT_DEVICE_TYPES (default xe-hpc), BUILD_UNIT_TESTS (default OFF),
#      ISHMEMY499_WORKAROUND (default 1; 0 configures like a plain FindMPI user and shows the
#      ticket's failure), RUN_EXAMPLES (default 1), GPUS (default 4,6)
set -o pipefail

WORKSPACE_ROOT=${WORKSPACE_ROOT:-"$HOME/shmem-workspace"}
SKILL_DIR="$WORKSPACE_ROOT/.claude/skills/mpich-test"
source "$SKILL_DIR/env.sh" || exit 1

set -e

I_SHMEM_SRC=${I_SHMEM_SRC:-"$WORKSPACE_ROOT/repos/ishmem"}
I_SHMEM_BUILD=${I_SHMEM_BUILD:-"$WORKSPACE_ROOT/build/ishmem-mpich"}
I_SHMEM_INSTALL=${I_SHMEM_INSTALL:-"$WORKSPACE_ROOT/install/ishmem-mpich"}
I_SHMEM_AOT_DEVICE_TYPES=${I_SHMEM_AOT_DEVICE_TYPES:-xe-hpc}
JOBS=${JOBS:-32}

test -f "$I_SHMEM_SRC/CMakeLists.txt"
if [[ ! -x "$MPICH_INSTALL/bin/mpicxx" ]]; then
    printf 'MPICH not found in %s; run build-mpich.sh first.\n' "$MPICH_INSTALL" >&2
    exit 1
fi

command -v icx icpx mpicxx mpiexec
icpx --version | head -1
"$MPICH_INSTALL/bin/mpichversion" | head -1
printf 'ishmem %s\n' "$(git -C "$I_SHMEM_SRC" log -1 --format='%h %s')"
mkdir -p "$I_SHMEM_BUILD"

MPI_ARGS=(-DMPI_DIR="$MPICH_INSTALL" -DMPI_CXX_COMPILER="$MPICH_INSTALL/bin/mpicxx")
if [[ ${ISHMEMY499_WORKAROUND:-1} != 0 ]]; then
    # ISHMEMY-499: setup_runtime_backends() calls find_package(MPI) inside a function, so
    # MPI_CXX_INCLUDE_DIRS is empty where src/ and test/ read it. Passing it as a cache variable
    # makes it visible everywhere.
    MPI_ARGS+=(-DMPI_CXX_INCLUDE_DIRS="$MPICH_INSTALL/include")
fi

cmake -S "$I_SHMEM_SRC" -B "$I_SHMEM_BUILD" \
    -DCMAKE_C_COMPILER=icx \
    -DCMAKE_CXX_COMPILER=icpx \
    -DCMAKE_BUILD_TYPE=RelWithDebInfo \
    -DCMAKE_INSTALL_PREFIX="$I_SHMEM_INSTALL" \
    "${MPI_ARGS[@]}" \
    -DMPIEXEC_EXECUTABLE="$MPICH_INSTALL/bin/mpiexec" \
    -DENABLE_MPI=ON \
    -DENABLE_OPENSHMEM=OFF \
    -DENABLE_IBGDA=OFF \
    -DISHMEM_DEFAULT_RUNTIME=MPI \
    -DENABLE_AOT_COMPILATION=ON \
    -DISHMEM_AOT_DEVICE_TYPES="$I_SHMEM_AOT_DEVICE_TYPES" \
    -DBUILD_EXAMPLES=ON \
    -DBUILD_UNIT_TESTS="${BUILD_UNIT_TESTS:-OFF}" \
    -DBUILD_PERF_TESTS=OFF \
    -DBUILD_APPS=OFF \
    -DCTEST_LAUNCHER=mpi \
    "$@" 2>&1 | tee "$I_SHMEM_BUILD/configure.log"
cmake --build "$I_SHMEM_BUILD" --parallel "$JOBS" 2>&1 | tee "$I_SHMEM_BUILD/build.log"
cmake --install "$I_SHMEM_BUILD" 2>&1 | tee "$I_SHMEM_BUILD/install.log"

# No Intel MPI may be linked or loaded; MPICH's libmpi is dlopened at run time.
if ldd "$I_SHMEM_BUILD/examples/1_helloworld" | grep -E 'libmpi|impi' | grep -v "$MPICH_INSTALL"; then
    echo "WARNING: 1_helloworld links an MPI other than $MPICH_INSTALL" >&2
fi

if [[ ${RUN_EXAMPLES:-1} != 0 ]]; then
    : > "$I_SHMEM_BUILD/examples.summary"
    for ex in 1_helloworld 2_get 3_library_apis 4_pi 5_pi_reduce 6_team_split_strided 7_uid; do
        [[ -x $I_SHMEM_BUILD/examples/$ex ]] || continue
        rc=0
        timeout 120 mpiexec -n 2 "$SKILL_DIR/gpu-bind.sh" "$I_SHMEM_BUILD/examples/$ex" \
            > "$I_SHMEM_BUILD/examples/$ex.log" 2>&1 || rc=$?
        printf '%-24s rc=%s\n' "$ex" "$rc" | tee -a "$I_SHMEM_BUILD/examples.summary"
    done
fi
printf '\nISHMEM with MPICH installed in %s\n' "$I_SHMEM_INSTALL"
