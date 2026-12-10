# Run env for ishmem OPENSHMEM runtime + IBGDA on CRI, from ishmem CI
# (.github/scripts/setup-ishmem-an.sh + test-configs/bmg-openshmem.sh + bmg-mpi-ibgda.sh).
# source env.sh    (env: OG_INSTALL, default ~/shmem-workspace/install/oshmem-gda; OG_ISHMEM, default $OG_INSTALL/ishmem; OG_SOS, default $OG_INSTALL/sos)
W=${W:-$HOME/shmem-workspace}
OG_INSTALL=${OG_INSTALL:-$W/install/oshmem-gda}
source /opt/intel/oneapi/setvars.sh --force >/dev/null 2>&1
export LD_LIBRARY_PATH=${OG_ISHMEM:-$OG_INSTALL/ishmem}/lib:$OG_INSTALL/ofi/lib:${OG_SOS:-$OG_INSTALL/sos}/lib:$LD_LIBRARY_PATH
# setup-ishmem-an.sh (common); FI_VERBS_IFACE=ib0 dropped: CRI NICs are RoCE v2, no IPoIB
export MLX5_SCATTER_TO_CQE=0 EnableImplicitScaling=0 NEOReadDebugKeys=1 I_MPI_OFFLOAD=1 I_MPI_OFFLOAD_RDMA=1
# bmg-openshmem.sh
export ISHMEM_RUNTIME=OPENSHMEM FI_PROVIDER=verbs OMP_NUM_THREADS=1
export ISHMEM_ENABLE_DEVICE_ATOMICS=0 RenderCompressedBuffersEnabled=0 ZE_ENABLE_PCI_ID_DEVICE_ORDER=1
# IGC_VISAOptions=-activeThreadsOnlyBarrier is BMG-specific: not set on CRI
# bmg-mpi-ibgda.sh
export ISHMEM_IB_ENABLE_IBGDA=1 ISHMEM_ENABLE_GPU_IPC=0
# CRI pinning: GPUs 0-3 (NUMA 0) with their NICs
export ISHMRUN_GPUS=${ISHMRUN_GPUS:-0,2} ISHMRUN_NICS=${ISHMRUN_NICS:-mlx5_0,mlx5_2} ISHMRUN_NUMA=${ISHMRUN_NUMA:-0,0}   # ISHMRUN_NUMA, and SHMEM_OFI_DOMAIN from ISHMRUN_NICS: ishmrun from PR #953
export I_MPI_FABRICS=${I_MPI_FABRICS:-shm}
