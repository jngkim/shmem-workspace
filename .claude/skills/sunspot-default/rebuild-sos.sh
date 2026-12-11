#!/usr/bin/env bash
# Rebuild install/sos (repos/SOS) against the current libfabric module (2.7.0; 2.3.1 was removed from
# Sunspot on 2026-12-08), with the configure flags of the previous install/sos build.
# Run inside a job: ~/shmem-workspace/.claude/skills/sunspot-default/qrun.sh ~/shmem-workspace/.claude/skills/sunspot-default/rebuild-sos.sh
set -eo pipefail
W=$HOME/shmem-workspace
source $W/.claude/skills/sunspot-default/env.sh
OFI=/opt/cray/libfabric/$(module -t list 2>&1 | sed -n 's|^libfabric/||p' | head -1)
[[ -f $OFI/include/rdma/fabric.h ]] || { echo "libfabric not found at $OFI" >&2; exit 1; }
SRC=$W/repos/SOS BLD=$W/build/sos INS=$W/install/sos
J=$(env -u OMP_NUM_THREADS nproc)
# Needs the FI_HMEM endpoint-caps fix (branch fix-scan-hmem-device-buffers, 61231472); without it
# exscan/inscan/ibput on device buffers segfault under ISHMEM_RUNTIME=OPENSHMEM.
if (( $(grep -c 'caps |= FI_HMEM' $SRC/src/transport_ofi.c) < 4 )); then
    echo "ERROR: $SRC lacks the FI_HMEM endpoint-caps fix; git -C $SRC checkout fix-scan-hmem-device-buffers" >&2
    exit 1
fi
echo "SOS $(git -C $SRC describe --tags --always) ($(git -C $SRC branch --show-current)) -> $INS, OFI $OFI, mpicc $(command -v mpicc)"

rm -rf "$BLD" "$INS"
mkdir -p "$BLD" && cd "$BLD"
$SRC/configure --prefix=$INS --with-ofi=$OFI --disable-fortran --disable-libtool-wrapper \
    --enable-ofi-mr=basic --enable-mr-endpoint --enable-ofi-manual-progress --enable-ofi-hmem \
    --enable-pmi-mpi CXX=mpicxx CC=mpicc FC=ifx > configure.log 2>&1 || { tail -30 configure.log; exit 1; }
echo "### SOS configure: OK"
make -j"$J" > build.log 2>&1 || { grep -m20 -i 'error' build.log; exit 1; }
make install > install.log 2>&1
echo "### SOS install: OK"
ldd $INS/lib/libsma.so | grep fabric
strings $INS/lib/libsma.so | grep -- "--with-ofi=" | head -1 || true
