#!/bin/bash
# Build libfabric (CI pin v2.4.0) and SOS (ishmem/main) with ishmem's CI script, unchanged.
# Sources: repos/ofi (v2.4.0), repos/sos (ishmem/main). Output: build/oshmem-gda/{ofi,sos}, install/oshmem-gda/{ofi,sos}.
set -e
W=${W:-$HOME/shmem-workspace}
source /opt/intel/oneapi/setvars.sh --force >/dev/null 2>&1
export REPO_DIR=$W/repos BUILD_DIR=${BUILD_DIR:-$W/build/oshmem-gda} INSTALL_DIR=${INSTALL_DIR:-$W/install/oshmem-gda}
export BUILD_TYPE=${BUILD_TYPE:-RelWithDebInfo}     # CI default is Release; -g -O2 for debugging
mkdir -p $BUILD_DIR
bash ${I_SHMEM_SRC:-$W/repos/ishmem}/scripts/build-deps.sh 2>&1 | tee $BUILD_DIR/deps.log
