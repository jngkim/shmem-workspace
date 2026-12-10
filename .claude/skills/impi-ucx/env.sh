# Source me: Intel MPI 2026.2 -> libfabric -> UCX (integ/ze-2026-11-25) -> Level Zero, 2 ranks on one node.
# Env in: GPUS (0,2), NICS (mlx5_0,mlx5_2), CPU_MASKS (NUMA 0 cores 0-31 / 32-63), UCX_FLAVOR (release),
#         PROVIDER (ucx), RNDV (unset; get_ppln = RDMA-read-only rendezvous, needed on PVC w/o one-way RDMA fix)
# Recipe (2026-12-09 UTC, from the user): I_MPI_OFFLOAD=1 I_MPI_OFFLOAD_RDMA=1 UCX_MEMTYPE_CACHE=n
#   I_MPI_OFI_PROVIDER=ucx UCX_TLS=dc,ud,rc,sm,self,ze_copy
# Pinning by Intel MPI: CPU I_MPI_PIN_DOMAIN, GPU I_MPI_OFFLOAD_CELL_LIST (hydra sets ZE_AFFINITY_MASK),
# NIC per rank through launch() (MPMD -env UCX_NET_DEVICES / ISHMEM_IB_DEV / ISHMEM_IBGDA_NIC).
WS=$HOME/shmem-workspace
GPUS=${GPUS:-0,2} NICS=${NICS:-mlx5_0,mlx5_2} UCX_FLAVOR=${UCX_FLAVOR:-release}
CPU_MASKS=${CPU_MASKS:-0xffffffff,0xffffffff00000000}

export LD_LIBRARY_PATH=$WS/install/ucx-$UCX_FLAVOR/lib:$LD_LIBRARY_PATH
export I_MPI_FABRICS=ofi I_MPI_OFI_PROVIDER=${PROVIDER:-ucx} I_MPI_OFFLOAD=1 I_MPI_OFFLOAD_RDMA=1
export UCX_MEMTYPE_CACHE=n UCX_TLS=${UCX_TLS:-dc,ud,rc,sm,self,ze_copy}
[ -n "$RNDV" ] && export UCX_RNDV_SCHEME=$RNDV
export I_MPI_PIN_DOMAIN="[$CPU_MASKS]" I_MPI_OFFLOAD_CELL_LIST=$GPUS I_MPI_OFFLOAD_PIN=1
export ZE_ENABLE_PCI_ID_DEVICE_MAPPING=1
IFS=',' read -r -a nic <<<"$NICS"
launch() {  # launch CMD ARGS...: one MPMD block per rank, rank r gets NIC r
    local args=() r
    for r in "${!nic[@]}"; do
        [ $r -gt 0 ] && args+=(:)
        args+=(-n 1 -env UCX_NET_DEVICES ${nic[$r]}:1 -env ISHMEM_IB_DEV ${nic[$r]} -env ISHMEM_IBGDA_NIC ${nic[$r]} "$@")
    done
    mpiexec "${args[@]}"
}
stuck() { ps -eLo user,pid,stat | awk '$1=="jeongnim" && $3 ~ /D/ {print $2}' | sort -u | tr '\n' ' '; }
ucx_env_desc() { echo "GPUS=$GPUS NICS=$NICS CPU=[$CPU_MASKS] UCX=$UCX_FLAVOR PROVIDER=$I_MPI_OFI_PROVIDER UCX_TLS=$UCX_TLS RNDV=${UCX_RNDV_SCHEME:-default}"; }
