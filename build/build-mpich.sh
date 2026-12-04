#!/usr/bin/env bash
# Build MPICH (ch4:ofi, Level Zero, PVC) for Intel SHMEM's MPI runtime (ISHMEMY-499).
# Usage: build-mpich.sh [extra configure args...]
# Env: MPICH_SRC, MPICH_BUILD, MPICH_INSTALL, JOBS; see .claude/skills/mpich-test/env.sh
#      MPICH_ENABLE_CXX=1 builds the C++ bindings (default off: no mpicxx.h, so ishmem and
#      applications need no MPICH_SKIP_MPICXX; the mpicxx wrapper is installed either way)
set -o pipefail

WORKSPACE_ROOT=${WORKSPACE_ROOT:-"$HOME/shmem-workspace"}
source "$WORKSPACE_ROOT/.claude/skills/mpich-test/env.sh" || exit 1

set -e

MPICH_SRC=${MPICH_SRC:-"$WORKSPACE_ROOT/repos/mpich"}
MPICH_BUILD=${MPICH_BUILD:-"$WORKSPACE_ROOT/build/mpich-pvc"}
JOBS=${JOBS:-32}
ZE_LIBDIR=$(pkg-config --variable=libdir level-zero)

command -v icx icpx ifx
icx --version
ifx --version
test -f "$MPICH_SRC/configure.ac"
test -f "$LIBFABRIC_ROOT/include/rdma/fabric.h"
test -f "$ZE_LIBDIR/libze_loader.so"
mkdir -p "$MPICH_BUILD"

# autogen.sh generates configure and the CVAR tables (src/include/mpir_cvars.h). Rerun it whenever
# the source commit changes; otherwise a pulled branch builds against stale tables.
MPICH_HEAD=$(git -C "$MPICH_SRC" rev-parse HEAD)
if [[ ! -x "$MPICH_SRC/configure" || $(cat "$MPICH_SRC/.autogen-head" 2>/dev/null) != "$MPICH_HEAD" ]]; then
    pushd "$MPICH_SRC"
    git submodule update --init modules/hwloc modules/json-c modules/mydef_boot
    ./autogen.sh --without-ofi --without-ucx 2>&1 | tee "$MPICH_BUILD/autogen.log"
    echo "$MPICH_HEAD" > .autogen-head
    popd
fi

CXX_ARGS=(--disable-cxx)
[[ ${MPICH_ENABLE_CXX:-0} != 0 ]] && CXX_ARGS=(--enable-cxx)

cd "$MPICH_BUILD"
"$MPICH_SRC/configure" \
    --prefix="$MPICH_INSTALL" \
    --with-device=ch4:ofi \
    --with-libfabric="$LIBFABRIC_ROOT" \
    --with-ze=yes \
    --with-ze-include=/usr/include \
    --with-ze-lib="$ZE_LIBDIR" \
    --without-cuda \
    --without-hip \
    --enable-ze-native=pvc \
    --enable-ze-revision-id=47 \
    "${CXX_ARGS[@]}" \
    CC=icx CXX=icpx FC=ifx F77=ifx \
    "$@" 2>&1 | tee configure-output.log
make -j "$JOBS" 2>&1 | tee build.log
make install 2>&1 | tee install.log
echo "$MPICH_HEAD" > "$MPICH_INSTALL/.mpich-head"
"$MPICH_INSTALL/bin/mpichversion"
printf '\nMPICH %s installed in %s\n' "${MPICH_HEAD:0:10}" "$MPICH_INSTALL"
