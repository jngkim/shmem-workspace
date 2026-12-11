#!/bin/bash
# CRI copy of ishmem scripts/build-ishmem.sh (CI): same cmake options, plus
# ISHMEM_AOT_DEVICE_TYPES (default xe-hpc,xe2 does not cover CRI), IBGDA on (MLX5),
# Python bindings off. Extra cmake -D args pass through.
set -e
W=${W:-$HOME/shmem-workspace}
source /opt/intel/oneapi/setvars.sh --force >/dev/null 2>&1
I_SHMEM_SRC=${I_SHMEM_SRC:-$W/repos/ishmem}
I_SHMEM_BUILD=${I_SHMEM_BUILD:-$W/build/oshmem-gda/ishmem}
I_SHMEM_INSTALL=${I_SHMEM_INSTALL:-$W/install/oshmem-gda/ishmem}
SOS_INSTALL=${SOS_INSTALL:-$W/install/oshmem-gda/sos}
[ -d "$SOS_INSTALL" ] || { echo "ERROR: no SOS at $SOS_INSTALL; run build-deps.sh" >&2; exit 1; }
mkdir -p $I_SHMEM_BUILD
cmake -S $I_SHMEM_SRC -B $I_SHMEM_BUILD \
    -DCMAKE_INSTALL_PREFIX=$I_SHMEM_INSTALL \
    -DCMAKE_BUILD_TYPE=${BUILD_TYPE:-RelWithDebInfo} \
    -DCMAKE_C_COMPILER=icx -DCMAKE_CXX_COMPILER=icpx \
    -DENABLE_MPI=ON \
    -DENABLE_AOT_COMPILATION=ON -DISHMEM_AOT_DEVICE_TYPES=${I_SHMEM_AOT_DEVICE_TYPES:-0x674f} \
    -DCTEST_LAUNCHER=mpi \
    -DENABLE_OPENSHMEM=ON -DSHMEM_DIR=$SOS_INSTALL \
    -DBUILD_APPS=ON -DBUILD_EXAMPLES=ON -DBUILD_PERF_TESTS=ON -DBUILD_UNIT_TESTS=ON \
    -DBUILD_PYTHON_BINDINGS=OFF \
    -DISHMEM_HOST_LINK_TYPE=${HOST_LINK_TYPE:-SHARED} \
    -DENABLE_IBGDA=${ENABLE_IBGDA:-ON} -DISHMEM_IBGDA_NIC_VENDOR=MLX5 \
    "$@" 2>&1 | tee $I_SHMEM_BUILD/configure.log
cmake --build $I_SHMEM_BUILD -j ${JOBS:-48} 2>&1 | tee $I_SHMEM_BUILD/build.log | grep -E 'error:|Error ' | head -20
cmake --install $I_SHMEM_BUILD > $I_SHMEM_BUILD/install.log 2>&1
echo "build rc=${PIPESTATUS[0]}"
