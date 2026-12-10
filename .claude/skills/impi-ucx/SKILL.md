---
name: impi-ucx
description: Build UCX with Level Zero (intel-staging/ucx integ/ze-2026-11-25) and evaluate/debug Intel MPI 2021.19 + libfabric 2.6 (ucx or mlx provider) + UCX + Level Zero on CRI (hq-cri-d32-c), with Intel MPI doing CPU/GPU/NIC pinning. Covers build-ucx.sh (devel/release), env.sh (recipe + pinned launch()), IMB-MPI1-GPU PingPong on device buffers (imb-gpu.sh), byte-verified small pooled device buffers (pooled-check.sh), ishmem examples over this stack with ISHMEM_DEBUG/I_MPI_DEBUG (ishmem-smoke.sh), and the known CRI issues (pooled dmabuf registration, no eager for GPU memory, ze_copy staging cost). Use when asked to build UCX, run Intel MPI over UCX/libfabric with GPU buffers, debug UCX ze transports, or check a UCX fix. Task record: shmem.dev.records tasks/0018-impi-ucx-ze.
---

# Intel MPI + libfabric + UCX + Level Zero (CRI)

Task record: `shmem.dev.records/tasks/0018-impi-ucx-ze/` (findings, numbers, decisions).

| What | Where |
|---|---|
| UCX source | `~/shmem-workspace/repos/ucx` = `github.com/intel-staging/ucx` `integ/ze-2026-11-25` @ `00c9db30b` (UCX 1.24.0); fix branch `fix/ze-copy-pooled-dmabuf` (§5) |
| UCX build / install | `build/ucx-{devel,release}` / `install/ucx-{devel,release}` |
| ishmem build | `build/ishmem-ucx` (main, IBGDA on, `ibgda-test/build.sh` with `I_SHMEM_BUILD`/`I_SHMEM_INSTALL`) |
| Results | `~/shmem-workspace/ucx-results/` |
| Toolchain | oneAPI 2026.2 in `/opt/intel/oneapi` (session env): Intel MPI 2021.19.2, libfabric 2.6.14 (`prov/libucx-fi.so`, `libmlx-fi.so` load our UCX through `LD_LIBRARY_PATH`) |

Before any build/run: check the node is free and no D-state procs (`stop-if-node-busy` memory). Use GPUs 0-3 (NUMA 0, NICs `mlx5_0..3`); default pair GPUs 0,2 with `mlx5_0`,`mlx5_2`.

## 1. Build UCX

```bash
bash ~/shmem-workspace/.claude/skills/impi-ucx/build-ucx.sh devel     # gtest, assertions, logging -> debugging
bash ~/shmem-workspace/.claude/skills/impi-ucx/build-ucx.sh release   # optimized + --enable-mt -> performance
```

- gcc, `--with-ze=yes --with-verbs --with-mlx5`; fails if ze is not enabled. `autogen.sh` runs once in the source.
- Rebuild after a source change: `make -j32 && make install` in `build/ucx-<flavor>`.
- `MLX5 modules: < >` in the summary is fine (optional sub-modules); mlx5 is under `IB modules`.
- Check: `install/ucx-release/bin/ucx_info -d` shows `rc/dc/ud_mlx5` x8, `ze_copy` (one device: deliberate cap, FIXME at `src/uct/ze/copy/ze_copy_iface.c`), `ze_ipc`.
- System UCX 1.22 is in `/usr/lib`: the UCX lib dir must come first in `LD_LIBRARY_PATH` (env.sh does it). Confirm with `UCX_LOG_LEVEL=info` (`loaded from .../install/ucx-...`).

## 2. Environment and pinning (`env.sh`)

`source ~/shmem-workspace/.claude/skills/impi-ucx/env.sh` sets the recipe and defines `launch CMD ARGS...`.

- Recipe (given for PVC; adapted on CRI): `I_MPI_FABRICS=ofi I_MPI_OFI_PROVIDER=ucx I_MPI_OFFLOAD=1 I_MPI_OFFLOAD_RDMA=1 UCX_MEMTYPE_CACHE=n UCX_TLS=dc,ud,rc,sm,self,ze_copy`.
  - `I_MPI_FABRICS=ofi` is required on one node, else Intel MPI uses shm and never loads libfabric.
  - `UCX_RNDV_SCHEME=get_ppln` (`RNDV=get_ppln`) is for PVC without the one-way RDMA fix only; on CRI it halves bandwidth (22.7 vs 41.7 GB/s at 2 MB).
  - `ucx` provider reports FI_HMEM (GPU buffers go to UCX). `mlx` does not: Intel MPI prints "FI_HMEM not detected ... falling back to Intel MPI GPU handling".
  - Intel MPI sets `UCX_TLS=rc,sm,self` when unset; a user `UCX_TLS` is honored.
- Pinning by Intel MPI (no `ishmrun`): CPU `I_MPI_PIN_DOMAIN='[0xffffffff,0xffffffff00000000]'` (cores 0-31 / 32-63), GPU `I_MPI_OFFLOAD_CELL_LIST=$GPUS` + `I_MPI_OFFLOAD_PIN=1` (hydra sets `ZE_AFFINITY_MASK` per rank; `I_MPI_OFFLOAD_DEVICE_LIST` is deprecated), NIC per rank by MPMD `-env`:
  ```bash
  mpiexec -n 1 -env UCX_NET_DEVICES mlx5_0:1 -env ISHMEM_IB_DEV mlx5_0 -env ISHMEM_IBGDA_NIC mlx5_0 ./app : \
          -n 1 -env UCX_NET_DEVICES mlx5_2:1 -env ISHMEM_IB_DEV mlx5_2 -env ISHMEM_IBGDA_NIC mlx5_2 ./app
  ```
  Without `UCX_NET_DEVICES`, UCX lanes spread over all 8 NICs (incl. socket 1).
- Knobs: `GPUS NICS CPU_MASKS UCX_FLAVOR PROVIDER UCX_TLS RNDV`. Verify with `I_MPI_DEBUG=5` (pinning table) and `UCX_LOG_LEVEL=info` (`intra-node cfg` lanes).
- Do not source `~/setup-env.sh` (its `UseKmdMigration=1` hangs shared USM on some GPUs).

## 3. Runs

```bash
S=~/shmem-workspace/.claude/skills/impi-ucx
OUT=ucx-results/x.log bash $S/imb-gpu.sh                      # IMB-MPI1-GPU PingPong, device buffers, 0..4 MB
OUT=ucx-results/p.log bash $S/pooled-check.sh                 # byte check, 64 small pooled bufs x 10 sizes (14.04M bytes)
OUT=$PWD/ucx-results/ish bash $S/ishmem-smoke.sh              # ishmem examples 1-6, ISHMEM_DEBUG=1 I_MPI_DEBUG=5 UCX info
```

- `imb-gpu.sh` env: `MSGLOG ITER BUF T`, plus any `UCX_*` (e.g. `UCX_LOG_LEVEL=trace UCX_FLAVOR=devel MSGLOG=6:6 ITER=5` for one size).
- ishmem runs: `ISHMEM_RUNTIME=MPI ISHMEM_IB_ENABLE_IBGDA=1 ISHMEM_ENABLE_GPU_IPC=0` (eval rule). Build first if `build/ishmem-ucx` is missing.
- Useful debug: `UCX_PROTO_INFO=y` (protocol table per memory type), `UCX_LOG_LEVEL=trace` on the devel build (`uct_md_mem_query(dmabuf ...) returned fd .. offset ..`, `ibv_reg_dmabuf_mr(... offset=...)`). Release build has logging compiled out.
- grep for `failed to register` (not `ERROR`: the env dump contains `UCX_HANDLE_ERRORS`).

## 4. Known CRI results (fixed UCX, recipe, GPUs 0,2)

| bytes | latency | note |
|---|---|---|
| 1 B - 2 KB | 6.2 us | rendezvous only: no eager for ze-device (0 B eager short, 1..129 rndv write, 130+ rndv read) |
| 2 MB / 4 MB | 41.7 / 45.0 GB/s | |
| mlx provider (Intel MPI GPU path) | 1.9 us at 1 B, 13.6 GB/s at 2 MB | |

- `UCX_RNDV_THRESH=16k` (force eager) = ~185 us: each `ze_copy` staging copy builds/closes/executes/syncs/resets a regular command list (`ze_copy_ep.c` `uct_ze_copy_ep_zcopy`), ~110 us on CRI.
- Adding `ze_ipc` to `UCX_TLS`: no small-message gain.

## 5. Pooled dmabuf registration bug and fix

- Symptom (stock branch): 16 B - 2 KB device messages ~2.3 ms, every send logs `ibv_reg_dmabuf_mr ... Invalid argument` / `failed to register ... (ze-device)`.
- Cause: the driver pools small device allocations (2 MB objects); `zeMemGetAddressRange` gives the sub-allocation base, so `ze_copy` reports `dmabuf_offset = 0` against a dmabuf of the whole pool object.
- Workaround: `NEOReadDebugKeys=1 EnableDeviceUsmAllocationPool=0`.
- Fix (local, uncommitted, branch `fix/ze-copy-pooled-dmabuf`, `src/uct/ze/copy/ze_copy_md.{c,h}`): for ZE_DEVICE memory, `mem_query` uses the driver extension `zeIntelMemGetHandleForAddressRange` (`level_zero/driver_experimental/zex_memory.h`, C++-only header, ABI mirrored; stypes `0x00030039`/`0x0003003A`; context translated with `zelLoaderTranslateHandle` type 2) to get the backing object's dmabuf and the offset; no dmabuf if the export fails. Driver 26.48.41571 supports it. Patch copy: task 0018 `assets/`.
- Checks after a UCX change: `pooled-check.sh` PASS, `imb-gpu.sh` 0 `failed to register`, trace shows non-page-aligned `offset=` in `ibv_reg_dmabuf_mr`.
