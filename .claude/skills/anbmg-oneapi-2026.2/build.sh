#!/usr/bin/env bash
# Like anbmg-default/build.sh (same cmake options and env overrides), but with oneAPI 2026.2 and
# its own build/install trees: build/ishmem-2026.2, install/ishmem-2026.2.
# Usage: build.sh [extra cmake -D args...]
set -eo pipefail
D=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
source "$D/oneapi.sh"
W=${WORKSPACE_ROOT:-"$HOME/shmem-workspace"}
export ISHMEM_BUILD=${ISHMEM_BUILD:-"$W/build/ishmem-2026.2"}
export ISHMEM_INSTALL=${ISHMEM_INSTALL:-"$W/install/ishmem-2026.2"}
exec "$D/../anbmg-default/build.sh" "$@"
