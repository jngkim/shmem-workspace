#!/usr/bin/env bash
# Per-PE binding for socket.sh: PE i -> i-th device of SUNSPOT_DEVS, CPUs/memory of SUNSPOT_SOCKET.
IFS=, read -ra devs <<< "$SUNSPOT_DEVS"
id=${PALS_LOCAL_RANKID:-${MPI_LOCALRANKID:?bind.sh needs PALS (PALS_LOCAL_RANKID) or hydra (MPI_LOCALRANKID)}}
export ZE_AFFINITY_MASK=${devs[$id]:?no device for local rank $id in SUNSPOT_DEVS=$SUNSPOT_DEVS}
export ONEAPI_DEVICE_SELECTOR=level_zero:0
[[ -n ${SUNSPOT_BIND_VERBOSE:-} ]] && echo "bind: $(hostname) rank $id socket $SUNSPOT_SOCKET ZE_AFFINITY_MASK=$ZE_AFFINITY_MASK ishmrun=${SUNSPOT_ISHMRUN:-ishmrun}" >&2
unset ISHMEM_SRC ISHMEM_BUILD ISHMEM_INSTALL ISHMEM_AOT_DEVICE_TYPES   # build-only, ishmem warns on them
exec numactl -N "$SUNSPOT_SOCKET" -m "$SUNSPOT_SOCKET" "${SUNSPOT_ISHMRUN:-ishmrun}" -n "$@"
