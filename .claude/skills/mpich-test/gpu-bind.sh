#!/bin/bash
# Pin local rank i to GPU ${GPUS[i]} (FLAT device index; default GPUs 4,6) and run the command.
# Works with Hydra mpiexec from MPICH or Intel MPI (MPI_LOCALRANKID). Use it in place of
# scripts/ishmrun where ishmrun rejects FLAT indices >= the number of cards.
IFS=, read -ra G <<< "${GPUS:-4,6}"
export ZE_AFFINITY_MASK=${G[$(( ${MPI_LOCALRANKID:-${PMI_RANK:-0}} % ${#G[@]} ))]}
exec "$@"
