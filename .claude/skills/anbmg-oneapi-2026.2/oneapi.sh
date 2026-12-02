# oneAPI 2026.2 selection shared by env.sh, srun.sh and build.sh. Exported so srun forwards it
# to the compute node, where anbmg-default/env.sh honors it.
export ONEAPI_ROOT_2026_2=${ONEAPI_ROOT_2026_2:-/home/sys_shmem/intel/oneapi/2026.2}
export ONEAPI_VARS=$ONEAPI_ROOT_2026_2/oneapi-vars.sh
export ONEAPI_FORCE=1
