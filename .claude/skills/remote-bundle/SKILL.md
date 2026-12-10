---
name: remote-bundle
description: Merge ishmem branches or innersource PRs (e.g. #921 + #927) into a clean standalone clone and package it for a remote/validation system that cannot reach innersource or the fork — a source tarball (no git needed on the remote) plus a git bundle (keeps history), with a manifest of the merged SHAs and sha256 sums. Covers prepare-bundle.sh, ref forms (pr:N, remote/branch, local branch, SHA), conflict handling, an optional local build check, and how to unpack or clone on the remote. Use when asked to prepare, bundle, package or ship merged branches/PRs to a system without git access.
---

# Package merged ishmem branches for a remote system

```bash
bash ~/shmem-workspace/.claude/skills/remote-bundle/prepare-bundle.sh NAME BASE [MERGE...]
# e.g. the ISHMEMY-499 validation set:
bash ~/shmem-workspace/.claude/skills/remote-bundle/prepare-bundle.sh \
    validate/mpich-cmake-root origin/fix/mpi-discovery-mpich origin/fix/cmake-config-root
```

- **Refs:** `pr:N` fetches the head of innersource PR N; `<remote>/<branch>` fetches that branch first; a local branch or a commit is used as is. `BASE` comes first, then each `MERGE` is merged with `--no-ff`, in order.
- **Source repo:** `SRC_REPO`, default `repos/ishmem-mpich`. Its remotes: `origin` = fork `jngkim/…ishmem`, `upstream` = innersource. For `pr:N` it uses `UPSTREAM_REMOTE` (default `upstream`). The script only fetches; it never changes that checkout.
- **Outputs:**
  - Clean clone `CLONE_DIR`, default `repos/<NAME, / → ->`, e.g. `repos/validate-mpich-cmake-root`. It has the one branch, no remotes and no worktree links.
  - In `OUT_DIR` (default `scratch/bundles/<same>`), each file named `<slug>-<sha8>`:
    - `.tar.gz`: source only, unpacks into `<slug>/`, and contains `MANIFEST.txt`.
    - `.bundle`: history; includes `HEAD`, so a plain `git clone` checks out the branch.
    - `.MANIFEST.txt`: merged refs and SHAs, plus unpack and clone instructions.
    - `.sha256`: checksums of the files above.
- **Refuses to overwrite** an existing `CLONE_DIR` or `OUT_DIR`. Remove them, or set different paths.
- **On a merge conflict** it aborts the merge, leaves the clone for inspection and exits 1. Resolve it on the real branches (or rebase one), then rerun. Don't hand-resolve inside the throwaway clone: the bundle would then contain a resolution that is in neither PR.
- `FETCH=0` skips fetching `<remote>/<branch>` refs and uses the remote-tracking refs as they are.

## Check that the merge builds before shipping (recommended)

The script only merges and packages. For MPICH runtime validation, build the clone with the mpich-test skill, and turn the workaround off if #921 is in the set:

```bash
cd ~/shmem-workspace
JOBS=64 ISHMEMY499_WORKAROUND=0 I_SHMEM_SRC=$PWD/repos/<slug> \
  I_SHMEM_BUILD=$PWD/build/<slug> I_SHMEM_INSTALL=$PWD/install/<slug> \
  bash build/build-ishmem-mpich.sh
```

Expected on tpi-dnp03: examples 1–6 rc=0, `7_uid` rc=1 (refuses non-Intel MPI by design). For Intel MPI use default-test with the clone as the source.

## On the remote system

Copy the files from `OUT_DIR` over (`scp`/`rsync`; no tar wrapping needed). Then:

```bash
sha256sum -c <slug>-<sha8>.sha256              # optional integrity check
tar -xzf <slug>-<sha8>.tar.gz                   # no git: source in <slug>/
git clone <slug>-<sha8>.bundle <slug>           # with git: branch checked out, history kept
```

- The tarball has no `.git`, so ishmem's CMake reports the git hash as `unknown` (the `ISHMEM_GIT_HASH` printed by `ISHMEM_VERSION`). The SHA is in `MANIFEST.txt`.
- The bundle has no remote to pull from. To ship an update, prepare a new bundle; the name changes with the SHA.

## Notes

- Bundles from earlier sessions (before this skill) had no `HEAD` and needed `git clone -b <branch>`.
- Large bundle (~130 MB for the full ishmem history) vs. ~1.3 MB tarball (2026-12-03).
