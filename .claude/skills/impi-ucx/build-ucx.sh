#!/bin/bash
# Build UCX (intel-staging, integ/ze-2026-11-25) with Level Zero support.
# Usage: build-ucx.sh [devel|release] [extra configure args]
#   devel   : contrib/configure-devel (logging, assertions, gtest, mt)  -> debugging
#   release : contrib/configure-release + --enable-mt                    -> performance
# Env: UCX_SRC (default repos/ucx), JOBS (default 32)
set -euo pipefail
WS=$HOME/shmem-workspace
FLAVOR=${1:-devel}; shift || true
UCX_SRC=${UCX_SRC:-$WS/repos/ucx}
BUILD=$WS/build/ucx-$FLAVOR
PREFIX=$WS/install/ucx-$FLAVOR
JOBS=${JOBS:-32}

case $FLAVOR in
  devel)   CONF=$UCX_SRC/contrib/configure-devel;   EXTRA=() ;;
  release) CONF=$UCX_SRC/contrib/configure-release; EXTRA=(--enable-mt) ;;
  *) echo "flavor must be devel or release"; exit 1 ;;
esac

[ -x $UCX_SRC/configure ] || (cd $UCX_SRC && ./autogen.sh)

mkdir -p $BUILD && cd $BUILD
CC=gcc CXX=g++ $CONF --prefix=$PREFIX --with-ze=yes --with-verbs --with-mlx5 \
    "${EXTRA[@]}" "$@" 2>&1 | tee configure.log
grep -E '^UCX build configuration|Transports|Device memory|Modules' -A0 configure.log || true
grep -q 'ze' <(sed -n '/UCX build configuration/,$p' configure.log) \
    || { echo "ERROR: ze not enabled"; exit 1; }
make -j$JOBS 2>&1 | tail -5
make install 2>&1 | tail -2
echo "installed: $PREFIX"
