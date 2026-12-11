#!/usr/bin/env bash
# Run a command on a Sunspot compute node with env.sh loaded.
#   - Inside a PBS job (PBS_JOBID set, e.g. after `qsub -I ...`): runs the command directly.
#   - PBS_JOB=<jobid> of a running job (e.g. from hold.sh), or PBS_NODE=<host>: ssh to that node
#     and run the command there in the current directory. No queueing.
#   - Otherwise: submits a non-interactive batch job (at most PBS_MAX_JOBS=4 of the user's jobs at
#     once; waits for a free slot), waits for it, prints the job log and returns the command's exit code.
#       qsub -A Intel-Punchlist -l nodes=1 -l filesystems=home -l walltime=$PBS_WALLTIME <script>
#     Logs go to $PBS_LOG_DIR (default ~/shmem-workspace/results/pbs).
# Usage: qrun.sh <command> [args...]
# Forwards exported ISHMEM_* (except module-set ISHMEM_ROOT), SOS_*, SUNSPOT_*, UNIT_*, BUILD_*, RUNTIME,
# JOBS, OUT, MODULE_RESET, WORKSPACE_ROOT, plus the names in QRUN_ENV (space-separated, e.g. FI_LOG_LEVEL)
# to the job or ssh session. Anything else set on the login node does not reach the job.
# Env: PBS_ACCOUNT (default Intel-Punchlist), PBS_QUEUE (default: server default, workq),
#      PBS_WALLTIME (default 0:30:00), PBS_MAX_JOBS (default 4), QSUB_ARGS, PBS_JOB, PBS_NODE
set -eo pipefail

if [[ $# -eq 0 ]]; then
    echo "Usage: $0 <command> [args...]" >&2
    exit 2
fi

SELF=$(readlink -f "${BASH_SOURCE[0]}")
DIR=$(dirname "$SELF")
CMD=$(printf '%q ' "$SELF" "$@")
# The job / ssh session does not inherit this shell's environment. Forward the variables the skill's
# scripts read (plus any names listed in QRUN_ENV) as `export` statements in front of the command.
# Module-provided variables (ISHMEM_ROOT, FI_*, MPIR_CVAR_*) are NOT forwarded: env.sh resets the modules.
FWD=$(compgen -e | grep -E '^(ISHMEM_|SOS_|SUNSPOT_|UNIT_|BUILD_|MODULE_RESET$|RUNTIME$|JOBS$|OUT$|WORKSPACE_ROOT$)' | grep -vx ISHMEM_ROOT || true)
FWD+=" ${QRUN_ENV:-}"
[[ -n ${QRUN_ENV:-} ]] && FWD+=" QRUN_ENV"
ENVCMD=""
for v in $FWD; do [[ -v $v ]] && ENVCMD+="export $v=$(printf '%q' "${!v}"); "; done

if [[ -z ${PBS_JOBID:-} ]]; then
    source "$DIR/pbs-lib.sh"
    if [[ -z ${PBS_NODE:-} && -n ${PBS_JOB:-} ]]; then
        PBS_NODE=$(pbs_exec_host "$PBS_JOB")
        [[ -n $PBS_NODE ]] || { echo "qrun.sh: job $PBS_JOB has no exec_host (not running?)" >&2; exit 1; }
    fi
    if [[ -n ${PBS_NODE:-} ]]; then
        # PBS_JOBID marks the remote side as "inside a job" so it runs the command instead of resubmitting.
        exec ssh -o BatchMode=yes "$PBS_NODE" "cd $(printf '%q' "$PWD") && { ${ENVCMD}PBS_JOBID=ssh:${PBS_JOB:-$PBS_NODE} $CMD; }"
    fi
    mkdir -p "$PBS_LOG_DIR"
    BASE="$PBS_LOG_DIR/qrun-$(date +%Y%m%d-%H%M%S)-$$"
    LOG="$BASE.out"
    printf '#!/bin/bash\ncd %q && { %s%s; }\n' "$PWD" "$ENVCMD" "$CMD" > "$BASE.sh"
    chmod +x "$BASE.sh"
    JOB=$(PBS_OUT="$LOG" pbs_submit qrun "$BASE.sh")
    echo "qrun.sh: job $JOB submitted, log $LOG" >&2
    trap 'echo "qrun.sh: interrupted; deleting job $JOB" >&2; qdel "$JOB" 2>/dev/null; exit 130' INT TERM
    rc=0; pbs_wait "$JOB" || rc=$?
    for _ in 1 2 3 4 5 6; do [[ -f $LOG ]] && break; sleep 5; done   # log stage-out lags job end
    cat "$LOG" 2>/dev/null || echo "qrun.sh: no job log at $LOG" >&2
    echo "qrun.sh: job $JOB log $LOG (exit $rc)" >&2
    exit $rc
fi

# env.sh resets the modules, which can overwrite QRUN_ENV variables (e.g. cray-pals sets PALS_PMI=pmix);
# the caller's values win
_qrun_saved=""
for v in ${QRUN_ENV:-}; do [[ -v $v ]] && _qrun_saved+="export $v=$(printf '%q' "${!v}"); "; done
source "$DIR/env.sh"
eval "$_qrun_saved"
exec "$@"
