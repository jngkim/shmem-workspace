#!/usr/bin/env bash
# Per-PE binding for socket.sh: CPUs and memory of CRI_SOCKET; GPU/NIC by local rank via ishmrun.
id=${MPI_LOCALRANKID:?bind.sh needs Hydra (MPI_LOCALRANKID)}
IFS=, read -ra nics <<< "$CRI_NICS"
# verbs: open only this rank's NIC (otherwise every rank holds a context on every NIC)
[ "${FI_PROVIDER:-}" = verbs ] && export FI_VERBS_DEVICE_NAME=${nics[$id]}
[[ -n ${CRI_BIND_VERBOSE:-} ]] && echo "bind: rank $id socket $CRI_SOCKET GPU ${ISHMRUN_GPUS} NIC ${nics[$id]} ishmrun=${CRI_ISHMRUN:-ishmrun}" >&2
exec numactl -N "$CRI_SOCKET" -m "$CRI_SOCKET" "${CRI_ISHMRUN:-ishmrun}" -c "$@"
