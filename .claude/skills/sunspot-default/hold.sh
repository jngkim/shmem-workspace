#!/usr/bin/env bash
# Reserve a Sunspot compute node with a sleeping non-interactive job, so commands can be run on it
# repeatedly through `PBS_JOB=<jobid> qrun.sh ...` (ssh) without queueing each time.
# Counts toward the PBS_MAX_JOBS=4 limit. Prints "<jobid> <node>" once the job is running.
# Release it with `qdel <jobid>` when done.
# Usage: hold.sh   Env: PBS_ACCOUNT, PBS_QUEUE, PBS_WALLTIME (default 0:30:00), PBS_MAX_JOBS, QSUB_ARGS
set -eo pipefail
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/pbs-lib.sh"
JOB=$(PBS_OUT="$PBS_LOG_DIR/hold-$(date +%Y%m%d-%H%M%S).out" pbs_submit hold -- /bin/sleep 86400)
for _ in $(seq 1 360); do
    NODE=$(pbs_exec_host "$JOB")
    [[ -n $NODE ]] && ssh -o BatchMode=yes -o ConnectTimeout=10 "$NODE" true 2>/dev/null \
        && { echo "$JOB $NODE"; exit 0; }
    sleep 10
done
echo "hold.sh: job $JOB still not running after 1 hour (qdel $JOB to cancel)" >&2
exit 1
