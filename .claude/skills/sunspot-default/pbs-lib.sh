#!/usr/bin/env bash
# Shared PBS helpers for qrun.sh / hold.sh (sourced, not executed).
# pbs_submit <name> <script|-- cmd...>: waits until the user has fewer than PBS_MAX_JOBS (default 4)
# queued/running jobs, then submits a non-interactive job
#   qsub -A $PBS_ACCOUNT -l nodes=1 -l filesystems=home -l walltime=$PBS_WALLTIME ...
# and prints its numeric job id. The slot check + qsub run under a lock, so concurrent callers
# cannot overshoot the limit.
PBS_LOG_DIR=${PBS_LOG_DIR:-$HOME/shmem-workspace/results/pbs}
PBS_MAX_JOBS=${PBS_MAX_JOBS:-4}

pbs_njobs() {   # queued + running + held jobs of this user
    qstat -u "$USER" 2>/dev/null | awk 'NR>5 && $10 ~ /^[QRHWE]$/' | wc -l
}

pbs_submit() {
    local name=$1; shift
    mkdir -p "$PBS_LOG_DIR"
    local lock="$PBS_LOG_DIR/.submit.lock" n job
    exec {fd}>"$lock"
    flock "$fd"
    while n=$(pbs_njobs); (( n >= PBS_MAX_JOBS )); do
        echo "pbs: $n jobs queued/running (limit $PBS_MAX_JOBS); waiting for a slot..." >&2
        sleep 30
    done
    # shellcheck disable=SC2086
    job=$(qsub -A "${PBS_ACCOUNT:-Intel-Punchlist}" ${PBS_QUEUE:+-q "$PBS_QUEUE"} \
        -l nodes=1 -l filesystems=home -l walltime="${PBS_WALLTIME:-0:30:00}" \
        -N "$name" -j oe -o "${PBS_OUT:-/dev/null}" ${QSUB_ARGS:-} "$@")
    sleep 2   # let qstat see the new job before the next caller counts
    flock -u "$fd"; exec {fd}>&-
    echo "${job%%.*}"
}

pbs_exec_host() {   # node of a job whose script is running (substate 42), empty otherwise.
    # In substate 41 (prerun/prologue) exec_host is already set but pam rejects ssh to the node.
    qstat -f "$1" 2>/dev/null | awk -F' = ' '/exec_host/ {split($2,a,"/"); h=a[1]}
        /substate/ {s=$2} END {if (s == 42) print h}'
}

pbs_wait() {   # wait for job to finish; return its Exit_status
    local job=$1 st
    while :; do
        st=$(qstat -xf "$job" 2>/dev/null | awk -F' = ' '/job_state/ {print $2}')
        [[ $st == F || -z $st ]] && break
        sleep 15
    done
    st=$(qstat -xf "$job" 2>/dev/null | awk -F' = ' '/Exit_status/ {print $2}')
    return "${st:-1}"
}
