#!/bin/bash
# Run ishmem's CI test flow (scripts/test-ishmem.sh: examples, test/apps/jacobi, test/unit)
# on an oshmem-gda build.  run-ci-tests.sh <label> <ishmem-build-dir> [tests-file]
# Env: OG_ISHMEM (ishmem install), ISHMRUN_GPUS/NICS/NUMA, I_SHMEM_SRC (scripts' tree).
W=${W:-$HOME/shmem-workspace}
L=$1; B=$(realpath $2); T=${3:-$W/.claude/skills/oshmem-gda/cri-openshmem-gda.tests}
OUT=$W/oshmem-gda-results/runs/$L; mkdir -p $OUT/bd
ln -sfn $B $OUT/bd/ishmem             # test-ishmem.sh takes ${BUILD_DIR}/ishmem
source $W/.claude/skills/oshmem-gda/env.sh
env | grep -E '^(ISHMEM|ISHMRUN|SHMEM|FI_|I_MPI|MLX5|ZE_|NEO|Render|Enable|LD_LIBRARY_PATH)' | sort > $OUT/env.txt
cp $T $OUT/tests-list.txt
stuck() { ps -eLo user,pid,stat | awk -v u=$USER '$1==u && $3 ~ /D/ {print $2}' | sort -u; }
BUILD_DIR=$OUT/bd bash ${I_SHMEM_SRC:-$W/repos/ishmem-oshmem-gda}/scripts/test-ishmem.sh $T > $OUT/ci.log 2>&1
echo "rc=$?" >> $OUT/ci.log
s=$(stuck); [ -n "$s" ] && { sleep 20; s=$(stuck); [ -n "$s" ] && ps -o pid,stat,wchan:32,etime,args -p $(echo $s|tr ' ' ,) > $OUT/stuck.txt; }
grep -E 'tests passed|test elapsed|::error::|expected failure|rc=' $OUT/ci.log > $OUT/summary.txt
