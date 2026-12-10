---
name: impi-ucx
description: Build UCX with Level Zero (intel-staging/ucx integ/ze-2026-11-25) and evaluate/debug Intel MPI 2021.19 + libfabric 2.6 (ucx or mlx provider) + UCX + Level Zero on CRI (hq-cri-d32-c), with Intel MPI doing CPU/GPU/NIC pinning. Covers build-ucx.sh (devel/release), env.sh (recipe + pinned launch()), IMB-MPI1-GPU PingPong on device buffers (imb-gpu.sh), byte-verified small pooled device buffers (pooled-check.sh), ishmem examples over this stack with ISHMEM_DEBUG/I_MPI_DEBUG (ishmem-smoke.sh), and the known CRI issues and their local UCX fixes (pooled dmabuf registration = silent corruption on stock, ze_copy staging on immediate command lists, eager threshold), UCX gtest and the Level Zero copy microbenchmark. Use when asked to build UCX, run Intel MPI over UCX/libfabric with GPU buffers, debug UCX ze transports, or check a UCX fix. Task record: shmem.dev.records tasks/0018-impi-ucx-ze.
---

# Intel MPI + libfabric + UCX + Level Zero (CRI)

Task record: `shmem.dev.records/tasks/0018-impi-ucx-ze/` (findings, numbers, decisions).

| What | Where |
|---|---|
| UCX source | `~/shmem-workspace/repos/ucx` = `github.com/intel-staging/ucx` `integ/ze-2026-11-25` @ `00c9db30b` (UCX 1.24.0); fix branch `fix/ze-copy-pooled-dmabuf` with both fixes, uncommitted (§5, §6); stock baseline worktree `repos/ucx-base` (§7) |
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

## 4. Known CRI results (both UCX fixes, recipe, GPUs 0,2)

| bytes | default | `UCX_RNDV_THRESH=4k` | mlx provider (Intel MPI GPU path) |
|---|---|---|---|
| 1 B - 256 B | 6.2 us | 3.4 us | 1.9 - 2.8 us |
| 1 KB / 2 KB | 6.4 us | 4.3 / 5.4 us | 2.9 / 4.7 us |
| 4 KB | 6.6 us | 6.6 us | 7.6 us |
| 2 MB / 4 MB | 41.7 / 45.0 GB/s | same | 13.6 / 9.0 GB/s |

- Default: no eager for ze-device (0 B eager short, 1..129 rndv write, 130+ rndv read) -> 6.2 us floor.
- `UCX_RNDV_THRESH=4k` is best for GPU buffers (eager <= 2 KB). It is global: effect on host buffers (eager to ~8 KB by default) not measured.
- Stock `ze_copy` staging on a regular command list: ~110 us per copy, so forced eager was ~185 us (section 6).
- Adding `ze_ipc` to `UCX_TLS`: no small-message gain.

## 5. Pooled dmabuf registration bug (B1) and fix

- Stock branch **corrupts data silently**: `pooled-check.sh` on stock `00c9db30b` with the driver pool on = 13,508,370 of 14,040,000 bytes wrong, 0 registration errors (page-aligned sub-allocations register at the wrong offset; the NIC writes other memory).
- Misaligned sub-allocations fail instead: 16 B - 2 KB device messages ~2.3 ms, every send logs `ibv_reg_dmabuf_mr ... Invalid argument` / `failed to register ... (ze-device)`.
- Cause: the driver pools small device allocations (2 MB objects); `zeMemGetAddressRange` gives the sub-allocation base, so `ze_copy` reports `dmabuf_offset = addr - base` against a dmabuf of the whole pool object.
- Workaround: `NEOReadDebugKeys=1 EnableDeviceUsmAllocationPool=0`.
- Fix (local, uncommitted, branch `fix/ze-copy-pooled-dmabuf`, `src/uct/ze/copy/ze_copy_md.{c,h}`): for ZE_DEVICE memory, `mem_query` uses the driver extension `zeIntelMemGetHandleForAddressRange` (`level_zero/driver_experimental/zex_memory.h`, C++-only header, ABI mirrored; stypes `0x00030039`/`0x0003003A`; context translated with `zelLoaderTranslateHandle` type 2) to get the backing object's dmabuf and the offset; no dmabuf if the export fails. Driver 26.48.41571 supports it.
- gtest fix in the same patch: `test/gtest/uct/test_md.cc` `mem_query_dmabuf` compares offsets relative to the buffer's own dmabuf offset (`uct.h` defines `dmabuf_offset` relative to the region named by the fd).
- Patch: task 0018 `assets/ucx-ze-copy-pooled-dmabuf.patch`.

## 6. ze_copy on immediate command lists

- `zecopy_bench.cpp` (Level Zero only): 64 B copy, `malloc` host memory: regular list 112 us, synchronous immediate list 1.16 us; host memory type matters only for regular lists.
  ```bash
  icpx -O2 $S/zecopy_bench.cpp -lze_loader -o build/zecopy_bench
  ZE_AFFINITY_MASK=0 numactl -N 0 -m 0 build/zecopy_bench 64 2000
  ```
- Fix (local, uncommitted, same branch, `ze_copy_iface.{c,h}`, `ze_copy_ep.c`, gtest `test/gtest/uct/ze/test_ze.cc`): one `zeCommandListCreateImmediate(..., ZE_COMMAND_QUEUE_MODE_SYNCHRONOUS)` list per engine; a copy is one append. Patch: task 0018 `assets/ucx-ze-copy-immediate-cmdlist.patch`. Independent of the B1 patch.

## 7. Checks after a UCX change

- `pooled-check.sh` PASS for the default and `UCX_RNDV_THRESH=4k` / `16k` (the latter two exercise `ze_copy` staging), release and devel.
- `imb-gpu.sh`: 0 `failed to register`; devel trace shows non-page-aligned `offset=` in `ibv_reg_dmabuf_mr`.
- UCX gtest, devel build:
  ```bash
  cd build/ucx-devel/test/gtest
  ZE_AFFINITY_MASK=0,1,2,3 numactl -N 0 -m 0 ./gtest --gtest_filter='ze_hooks.*:test_ze_*:ze_cpy/*:ze_copy/*:ze_ipc/*'
  ```
  Expected (2026-12-10): 85 pass, 3 fail on the fd-leak counter only (`test_md_dmabuf.mem_query_dmabuf`, `test_ze_ipc_rma_xproc.put_get`, `...put_get_importer_fd_equals_export_fd`), same as stock.
- Stock baseline for comparisons: worktree `repos/ucx-base` @ `00c9db30b`, built in `build/ucx-devel-base` (installed in its `install/`); prepend `build/ucx-devel-base/install/lib` to `LD_LIBRARY_PATH` after sourcing `env.sh`.
