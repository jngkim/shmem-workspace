#!/usr/bin/env bash
# Merge ishmem branches/PRs into a clean standalone clone and package it for a system that cannot
# reach the git remotes: a source tarball (no git needed) and a git bundle (history, needs git).
#
# Usage: prepare-bundle.sh NAME BASE [MERGE...]
#   NAME   branch name in the clone and prefix of the outputs, e.g. validate/mpich-cmake-root
#   BASE, MERGE: pr:N (innersource PR head), <remote>/<branch>, a local branch, or a commit.
#          MERGE refs are merged into BASE with --no-ff, in order.
# Env: WORKSPACE_ROOT (~/shmem-workspace), SRC_REPO ($WORKSPACE_ROOT/repos/ishmem-mpich),
#      UPSTREAM_REMOTE (upstream; the remote for pr:N), CLONE_DIR ($WORKSPACE_ROOT/repos/<NAME
#      with / -> ->), OUT_DIR ($WORKSPACE_ROOT/scratch/bundles/<same>), FETCH (1; 0 = no fetch)
set -euo pipefail

if (($# < 2)); then
    sed -n '2,12p' "$0" >&2
    exit 2
fi
NAME=$1
shift

WORKSPACE_ROOT=${WORKSPACE_ROOT:-"$HOME/shmem-workspace"}
SRC_REPO=${SRC_REPO:-"$WORKSPACE_ROOT/repos/ishmem-mpich"}
UPSTREAM_REMOTE=${UPSTREAM_REMOTE:-upstream}
SLUG=${NAME//\//-}
CLONE_DIR=${CLONE_DIR:-"$WORKSPACE_ROOT/repos/$SLUG"}
OUT_DIR=${OUT_DIR:-"$WORKSPACE_ROOT/scratch/bundles/$SLUG"}
FETCH=${FETCH:-1}

die() {
    printf 'prepare-bundle: %s\n' "$*" >&2
    exit 1
}
src() { git -C "$SRC_REPO" "$@"; }

src rev-parse --git-dir > /dev/null 2>&1 || die "SRC_REPO is not a git repo: $SRC_REPO"
[[ -e $CLONE_DIR ]] && die "CLONE_DIR exists, remove it or set CLONE_DIR: $CLONE_DIR"
[[ -e $OUT_DIR ]] && die "OUT_DIR exists, remove it or set OUT_DIR: $OUT_DIR"

# Resolve each ref to a commit in SRC_REPO, fetching first. LABELS keep the name for messages.
SHAS=()
LABELS=()
for ref in "$@"; do
    case $ref in
        pr:*)
            n=${ref#pr:}
            [[ $n =~ ^[0-9]+$ ]] || die "bad PR number: $ref"
            src fetch -q "$UPSTREAM_REMOTE" "refs/pull/$n/head" || die "cannot fetch $ref"
            sha=$(src rev-parse FETCH_HEAD)
            label="PR #$n"
            ;;
        *)
            remote=${ref%%/*}
            if [[ $ref == */* ]] && src remote | grep -qx "$remote"; then
                ((FETCH)) && { src fetch -q "$remote" "${ref#*/}" || die "cannot fetch $ref"; }
                sha=$(src rev-parse --verify -q "refs/remotes/$ref^{commit}" || src rev-parse FETCH_HEAD)
            else
                sha=$(src rev-parse --verify -q "$ref^{commit}") || die "unknown ref: $ref"
            fi
            label=$ref
            ;;
    esac
    SHAS+=("$sha")
    LABELS+=("$label")
    printf '%-40s %s\n' "$label" "$(src log -1 --format='%h %s' "$sha")"
done

# Clean clone: only the commits needed, no remotes.
git init -q "$CLONE_DIR"
cd "$CLONE_DIR"
for i in "${!SHAS[@]}"; do
    git fetch -q "$SRC_REPO" "${SHAS[$i]}"
done
git checkout -q -b "$NAME" "${SHAS[0]}"
for ((i = 1; i < ${#SHAS[@]}; i++)); do
    if ! git merge -q --no-ff "${SHAS[$i]}" \
        -m "Merge ${LABELS[$i]} (${SHAS[$i]:0:8}) into ${LABELS[0]} for validation"; then
        git merge --abort || true
        die "merge of ${LABELS[$i]} conflicts; clone left at $CLONE_DIR for inspection"
    fi
done
HEAD_SHA=$(git rev-parse HEAD)
SHORT=${HEAD_SHA:0:8}

mkdir -p "$OUT_DIR"
BASE="$OUT_DIR/$SLUG-$SHORT"
{
    printf 'ishmem source for %s @ %s, prepared %s UTC on %s\n\n' \
        "$NAME" "$HEAD_SHA" "$(date -u '+%F %T')" "$(hostname -s)"
    printf 'Merged (first is the base):\n'
    for i in "${!SHAS[@]}"; do
        printf '  %-28s %s  %s\n' "${LABELS[$i]}" "${SHAS[$i]}" "$(git log -1 --format=%s "${SHAS[$i]}")"
    done
    printf '\nNo git:   tar -xzf %s.tar.gz         (unpacks into %s/)\n' "$SLUG-$SHORT" "$SLUG"
    printf 'With git: git clone %s.bundle %s   (branch %s checked out)\n' "$SLUG-$SHORT" "$SLUG" "$NAME"
    printf '\nIn the tarball, CMake reports the git hash as "unknown"; this file records it.\n'
} > "$BASE.MANIFEST.txt"

# --add-file keeps the file name, so stage it as MANIFEST.txt for the tarball's top level.
STAGE=$(mktemp -d)
cp "$BASE.MANIFEST.txt" "$STAGE/MANIFEST.txt"
git archive --format=tar.gz --prefix="$SLUG/" \
    --add-file="$STAGE/MANIFEST.txt" -o "$BASE.tar.gz" HEAD
rm -rf "$STAGE"
# HEAD is included so a plain `git clone <bundle>` checks out the branch.
git bundle create -q "$BASE.bundle" HEAD "$NAME"
git bundle verify -q "$BASE.bundle" > /dev/null
(cd "$OUT_DIR" && sha256sum "$SLUG-$SHORT".{tar.gz,bundle,MANIFEST.txt} > "$SLUG-$SHORT.sha256")

printf '\nClone:   %s (%s @ %s)\n' "$CLONE_DIR" "$NAME" "$SHORT"
ls -l "$OUT_DIR" | tail -n +2
