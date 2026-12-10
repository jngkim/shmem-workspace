---
name: oshmem-gda
description: Build and test Intel SHMEM's OpenSHMEM runtime (ISHMEM_RUNTIME=OPENSHMEM, SOS over OFI verbs) with IBGDA on (ENABLE_IBGDA=ON) on CRI (hq-cri-d32-c, GPUs 0-3, mlx5_0..3 RoCE), based on ishmem's CI/CD scripts for BMG (scripts/build-deps.sh, build-ishmem.sh, test-ishmem.sh, test-configs/bmg-openshmem.sh + bmg-mpi-ibgda.sh). Covers building libfabric v2.4.0 + SOS (innersource ishmem/main, or upstream Sandia-OpenSHMEM/SOS for recording failures), the CRI build of ishmem, the run env, the CI test flow with a skip list, DD=0 vs DD=1, swapping SOS builds, the known findings (init fcollect hang fixed by PR #953, ishmrun socket split, upstream SOS host memcpy of device memory -> D-state). Use when asked to build/test ishmem with the OpenSHMEM runtime and IBGDA, run the BMG CI flow on CRI, or evaluate an SOS branch with ishmem.
---

# OpenSHMEM runtime + IBGDA on CRI (from the BMG CI scripts)

| What | Where |
|---|---|
| ishmem | worktree `repos/ishmem-oshmem-gda` = fork branch `fix/openshmem-ibgda-init` (draft PR #953: fcollect fix + `ishmrun` `ISHMRUN_NUMA`/`SHMEM_OFI_DOMAIN`) |
| libfabric | `repos/ofi` = ofiwg/libfabric `v2.4.0` (CI pin `OFI_REF` in `.github/ci-config.sh`) |
| SOS | `repos/sos` = innersource `libraries.runtimes.hpc.shmem.sos` `ishmem/main` (`0434c934`); `repos/sos-upstream` = `Sandia-OpenSHMEM/SOS` `main` (`35aea873`) |
| Builds / installs | `build/oshmem-gda/{ofi,sos,sos-upstream,ishmem-fc,ishmem-fc917}`, `install/oshmem-gda/...` |
| Results | `~/shmem-workspace/oshmem-gda-results/` (runs/<label>/{ci.log,summary.txt,env.txt}, DMESG-NOTES.md) |

Before any build/run: the node must be free and have no D-state processes (`stop-if-node-busy`). Use GPUs 0-3 (NUMA 0): pairs 0,2 (`mlx5_0`,`mlx5_2`) and 1,3. Dates in UTC (`date -u`; the node's local clock is UTC+8).

## 1. Build

```bash
S=~/shmem-workspace/.claude/skills/oshmem-gda
bash $S/build-deps.sh                     # CI scripts/build-deps.sh unchanged: OFI + SOS, BUILD_TYPE=RelWithDebInfo
I_SHMEM_SRC=~/shmem-workspace/repos/ishmem-oshmem-gda I_SHMEM_BUILD=~/shmem-workspace/build/oshmem-gda/ishmem-fc \
  I_SHMEM_INSTALL=~/shmem-workspace/install/oshmem-gda/ishmem-fc bash $S/build-ishmem.sh
```

- `build-ishmem.sh` is CI's `build-ishmem.sh` plus `ISHMEM_AOT_DEVICE_TYPES=0x674f` (the default `xe-hpc,xe2` misses CRI), `ENABLE_IBGDA=ON` (MLX5), Python bindings off; extra `-D` args pass through.
- Another SOS: `SOS_SRC=... SOS_BUILD=... SOS_INSTALL=...` with `repos/ishmem/scripts/build-deps.sh` (it also rebuilds OFI in place, a few seconds). Upstream SOS needs `git submodule update --init` first (its `autogen.sh` requires `modules/tests-sos`; `ishmem/main` removed it).
- libfabric check: `fi_info -l` lists `verbs`; `FI_PROVIDER=verbs fi_info -c FI_HMEM -t FI_EP_RDM` gives `verbs;ofi_rxm` on `mlx5_0..7`; `HAVE_ZE 1` in `build/oshmem-gda/ofi/config.h`.

## 2. Environment (`env.sh`)

`source $S/env.sh` with `OG_INSTALL` (default `install/oshmem-gda`), `OG_ISHMEM` (ishmem install, e.g. `.../ishmem-fc`), `OG_SOS` (SOS install, default `$OG_INSTALL/sos`). Never pass positional args to it.

- From CI: `setup-ishmem-an.sh` common vars, `bmg-openshmem.sh` (`ISHMEM_RUNTIME=OPENSHMEM FI_PROVIDER=verbs`, ...), `bmg-mpi-ibgda.sh` (`ISHMEM_IB_ENABLE_IBGDA=1 ISHMEM_ENABLE_GPU_IPC=0`).
- CRI changes: no `FI_VERBS_IFACE=ib0` (RoCE v2, no IPoIB), no BMG `IGC_VISAOptions`; `ISHMRUN_GPUS=0,2 ISHMRUN_NICS=mlx5_0,mlx5_2 ISHMRUN_NUMA=0,0`.
- `ISHMRUN_NUMA` and the OPENSHMEM `SHMEM_OFI_DOMAIN` export exist only in the PR #953 `ishmrun`. Main's `ishmrun` puts rank 1 on socket 1 with GPUs 0,2 and SOS then picks `mlx5_5`.
- Check: `SHMEM_DEBUG=1` prints `OFI provider: verbs;ofi_rxm ... domain: mlx5_0` / `mlx5_2`; `ISHMEM_DEBUG=1` prints `IBGDA in effect: enabled=1`.

## 3. Runs

```bash
OG_ISHMEM=~/shmem-workspace/install/oshmem-gda/ishmem-fc bash $S/run-ci-tests.sh <label> build/oshmem-gda/ishmem-fc [tests-file]
```

- Runs CI's `scripts/test-ishmem.sh` (examples, `test/apps/jacobi`, `test/unit`, 30 s timeout) from `I_SHMEM_SRC`'s tree; the build is passed through `BUILD_DIR` with a symlink, so no `ISHMEM_BUILD` env var leaks into the tests.
- Tests files: `cri-openshmem-gda.tests` (copy of `bmg-openshmem.tests`, 19 skips) or `none.tests` (run everything). Format `s|s2|s3|x <test>`.
- DD=0: `ISHMEM_IBGDA_DIRECT_DOORBELL=0` before the command (`ishmrun` defaults to 1).
- Another SOS: add `OG_SOS=~/shmem-workspace/install/oshmem-gda/sos-upstream`.
- Single binary: `source $S/env.sh; mpiexec -n 2 ~/shmem-workspace/repos/ishmem-oshmem-gda/scripts/ishmrun ./put --test_modes device`.
- The IBGDA "Direct doorbell hits" counters print 0 under every runtime (not populated). To confirm the IBGDA path, compare device `put_bw` latency against `ISHMEM_RUNTIME=MPI` (same with IBGDA on).

## 4. Known results (2026-12-10 UTC, GPUs 0,2)

| Run | Result |
|---|---|
| main, OPENSHMEM + IBGDA | `ishmem_init` hang: IBGDA init fcollect on non-symmetric buffers; SOS verbs put to unregistered memory (dmesg: mlx5 `local protection error`), never reported |
| main + fcollect fix, DD=1, BMG skips / the 19 skips | 191/191, 19/19 (examples 7/7, jacobi 1/1) |
| device `put_bw` 8 B, IBGDA on | OPENSHMEM 11.35 us = MPI 11.34 us; IBGDA off 20.7 us |
| DD=0, no skips | 190/210: 20 device blocking put/get/signal timeouts = main DD=0 bug; with #917+#918 (`ishmem-fc917`) 20/20 pass |
| upstream SOS `35aea873`, DD=1, no skips | host SIGSEGV reading device USM in `__intel_avx_rep_memcpy` (proxy core), then xe job timeout/engine reset and D state in `uverbs_dmabuf_fd_destroy_uobj`; wedges GPUs 0,2 |

- Upstream SOS is evaluated to **record failures only; do not fix it**.
- A crashing test leaves D-state processes and every later launch hangs (`ishmrun` runs `sycl-ls`, which touches all GPUs). Stop the suite at the first crash; check `ps -eo stat,wchan,cmd | awk '$1 ~ /D/'` after every run. `ulimit -c unlimited` before a run keeps core dumps (default 0).
- Kernel log needs root; ask the user for `dmesg` output.
