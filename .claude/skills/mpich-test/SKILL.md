---
name: mpich-test
description: Build MPICH (ch4:ofi with Level Zero) and Intel SHMEM with MPICH as the MPI runtime (ISHMEMY-499), on PVC (tpi-dnp03), BMG (anbmg) and CRI (hq-cri-d32-c, IBGDA on), and run the examples, unit or perf tests under MPICH's mpiexec (run-cri.sh on CRI). Covers build-mpich.sh, build-ishmem-mpich.sh, the env (no Intel MPI in the path), the ISHMEMY-499 CMake workaround and how to show the failure without it, GPU pinning with gpu-bind.sh, and what is expected not to work (7_uid, pkg-config). Use when asked to build or test ishmem with MPICH, rebuild MPICH after a pull, or check a fix for MPI discovery. For Intel MPI builds use default-test.
---

# Intel SHMEM with MPICH (ISHMEMY-499)

| What | Path (defaults, overridable via env) |
|---|---|
| MPICH source | `~/shmem-workspace/repos/mpich`, branch `aurora_test` |
| MPICH build / install | `~/shmem-workspace/build/mpich-pvc` / `~/shmem-workspace/install/mpich` (`MPICH_BUILD`, `MPICH_INSTALL`) |
| ishmem source | `I_SHMEM_SRC`, default `~/shmem-workspace/repos/ishmem`. That checkout may be on a feature branch, so for `main` use a worktree, e.g. `repos/ishmem-mpi-portable` |
| ishmem build / install | `~/shmem-workspace/build/ishmem-mpich` / `~/shmem-workspace/install/ishmem-mpich` (`I_SHMEM_BUILD`, `I_SHMEM_INSTALL`) |

## 1. Environment

```bash
source ~/shmem-workspace/.claude/skills/mpich-test/env.sh
```

- It sources only the oneAPI `umf`, `tcm`, `compiler` and `dpl` components, then libfabric from
  `/opt/intel/oneapi/libfabric/latest` (2.6 with oneAPI 2026.2; override with `LIBFABRIC_ENV`), then
  the Agama 38308 GPU runtime on tpi-dnp03.
- **Never `setvars.sh`**: it would put Intel MPI ahead of MPICH. `env.sh` also unsets
  `I_MPI_ROOT`. Without that, ishmem's CMake warns that FindMPI prefers `I_MPI_ROOT` over
  `MPI_DIR`.
- MPICH's `bin`/`lib`/`pkgconfig` go first. `ISHMEM_MPI_LIB_NAME` is pinned to
  `$MPICH_INSTALL/lib/libmpi.so`, because ishmem `dlopen`s the MPI library at run time.
- It defaults `ZE_FLAT_DEVICE_HIERARCHY=FLAT`.
- Check: `which mpiexec` must be `$MPICH_INSTALL/bin/mpiexec`. A conda env (e.g. `torch-xpu`)
  ships its own `mpiexec`, which wins if MPICH isn't installed.

## 2. Build MPICH

```bash
JOBS=64 bash ~/shmem-workspace/build/build-mpich.sh [extra configure args]
```

- Configure: `ch4:ofi`, `--with-ze`, `--enable-ze-native=pvc`, `--disable-cxx`, `CC=icx CXX=icpx FC=ifx`.
- **No C++ bindings (default since 2026-12-03):** `mpi.h` never includes `mpicxx.h` (not installed), so
  neither ishmem nor applications need `MPICH_SKIP_MPICXX`. Measured: #921 with the define removed builds
  with the same 4 (`sycl::plus`) warnings as with it, examples 1–6 pass; a C++ file including `mpi.h`
  under `-Wall -Wextra -Wconversion -Wsign-conversion` gives 0 warnings vs 26 with the C++ bindings.
  The `mpicxx` wrapper is still installed. `MPICH_ENABLE_CXX=1` builds the bindings; the previous
  build with them is kept in `install/mpich-cxx` (its wrappers point at `install/mpich`).
- libfabric is oneAPI's (`--with-libfabric=$LIBFABRIC_ROOT`, `/opt/intel/oneapi/libfabric/2.6`);
  `ldd $MPICH_INSTALL/lib/libmpi.so` shows it. The `--without-ofi --without-ucx` given to
  `autogen.sh` only skips preparing MPICH's bundled libfabric/UCX submodules. It does not
  build MPICH without OFI.
- `autogen.sh` reruns whenever the MPICH commit differs from `repos/mpich/.autogen-head`. After a
  `git pull`, stale generated CVAR tables fail the build with errors like `use of undeclared
  identifier 'MPIR_CVAR_CH4_OFI_GPU_MMAP_CACHE'`. A failed build leaves a half-configured tree:
  `rm -rf build/mpich-pvc` before retrying.
- The installed commit is in `$MPICH_INSTALL/.mpich-head`.
- With `JOBS=64`: about 6 minutes for configure, build and install (2026-12-01), plus a few minutes for autogen when it reruns.

## 3. Build ishmem against MPICH and run the examples

```bash
JOBS=64 I_SHMEM_SRC=~/shmem-workspace/repos/ishmem-mpi-portable \
    bash ~/shmem-workspace/build/build-ishmem-mpich.sh [extra -D args]
```

- Configures `ENABLE_MPI=ON`, OpenSHMEM and IBGDA off, AOT `xe-hpc` (`I_SHMEM_AOT_DEVICE_TYPES`),
  and `-DCTEST_LAUNCHER=mpi` with `MPIEXEC_EXECUTABLE` set to MPICH's.
- **ISHMEMY-499 workaround (default on):** `-DMPI_CXX_INCLUDE_DIRS=$MPICH_INSTALL/include`.
  `find_package(MPI)` runs inside `setup_runtime_backends()` (`cmake/utils.cmake`), so its result
  variables never reach `src/` and `test/`. Intel MPI only works because its headers are on the
  compiler's default path. `ISHMEMY499_WORKAROUND=0` shows the failure: `fatal error: 'mpi.h'
  file not found` in `src/runtime/runtime_mpi.cpp`. Drop the workaround once a fix is on `main`.
- It checks with `ldd` that no Intel MPI is linked. The MPI library is `dlopen`ed, not linked.
- It then runs examples 1–7 with `mpiexec -n 2 gpu-bind.sh` (GPUs 4,6; `GPUS=a,b` to change) and
  writes `$I_SHMEM_BUILD/examples.summary` plus a log per example. `RUN_EXAMPLES=0` skips this.
- `BUILD_UNIT_TESTS=ON` adds the unit tests (long AOT build). Run them with
  `ctest --test-dir $I_SHMEM_BUILD/test/unit` (uses `ishmrun`), or replay them with
  `gpu-bind.sh` when you need GPUs 4,6. `ishmrun` on `main` rejects FLAT indices ≥ 4 (task 0017,
  I18).

## 4. Expected results (measured 2026-12-01, tpi-dnp03, `main` @ `02356b5f`, MPICH `be5b93a132`)

| Example | Result |
|---|---|
| 1_helloworld, 2_get, 3_library_apis, 4_pi, 5_pi_reduce, 6_team_split_strided | pass |
| 7_uid | **refuses by design**: "detected MPI does not appear to be Intel(R) MPI Library". uid init over the MPI runtime uses Intel MPI's MPCP (`I_MPI_MPCP_*`). It's launcher-free (`RANK`, `WORLD_SIZE`, `MASTER_ADDR`, `MASTER_PORT`, one process per rank), so running it under `mpiexec` gives "WORLD_SIZE environment variable not set!" instead |

Unit suite, 2 PEs, scans excluded, GPUs 4,6 (`run_unit.py` with `gpu-bind.sh`-style pinning), on
`fix/mpi-discovery-mpich` (2026-12-01): **169/179**. The failures are in MPICH, not in ishmem's
MPI discovery. On the same GPUs with Intel MPI, these tests pass, apart from
`int_amos_host_compare_swap`:
- `ibput-{device,host_device_device}`, `signal_wait_until_host`: abort on
  `mpl_gpu_ze.c:707: close_handle: Assertion 'ret != -1'` (Level Zero IPC handle close);
- `int_amos_host`, `int_amos_host_compare_swap`: segfault in MPICH's `MPI_Fetch_and_op`;
- `ibget-{device,host_device_device,on_queue}`, `wait_until-on_queue`, `wait_until_all-on_queue`:
  abort or 90 s timeout.

Known gaps with MPICH (not fixed in the workspace):
- `ishmem.pc`/`ishmem-shared.pc` say `Requires: impi`. On tpi-dnp03 that resolves to the
  system `/usr/local/share/pkgconfig/impi.pc` (Intel MPI 2021.15), so `pkg-config --libs ishmem`
  adds Intel MPI's `-lmpi -lmpicxx -lmpifort` to an MPICH build. Elsewhere it fails.
- The examples' `ldd` shows no MPI at all, so a mixed-up MPI only shows at run time:
  check `ISHMEM_MPI_LIB_NAME`.

## 5. anbmg (BMG, Arc Pro B60): differences and results

`env.sh` detects `anbmg*` hosts and switches to an anbmg branch (measured 2026-12-02 UTC,
`fix/mpi-discovery-mpich` @ `7bbf97be`, MPICH `be5b93a132`, oneAPI 2026.2, PPA GPU runtime 26.27 /
Level Zero loader 1.32):
- **Toolchain:** oneAPI 2026.2's unified layout has no per-component `vars.sh`, so it loads the
  anbmg-oneapi-2026.2 environment (oneAPI, PPA runtime, BMG settings incl.
  `ISHMEM_ENABLE_DEVICE_ATOMICS=0`). It then removes `<oneapi>/include` from `CPATH`,
  `C_INCLUDE_PATH` and `CPLUS_INCLUDE_PATH` (that directory holds Intel MPI's `mpi.h`, which would
  hide ISHMEMY-499) and unsets `I_MPI_ROOT`.
- **libfabric:** `LIBFABRIC_ROOT` is a libfabric-only prefix of symlinks into oneAPI 2026.2
  (`install/libfabric-oneapi-2026.2`: `include/rdma`, `lib/libfabric.so*`). `--with-libfabric` on the
  oneAPI root would put Intel MPI's headers on MPICH's include path.
- **`FI_PROVIDER=verbs`** (as CI's `bmg-mpi`). By default MPICH picks `ucx`/`mlx`, and every example
  aborts or segfaults in `libucs`.
- **Level Zero loader link:** MPICH's MPL `dlopen("libze_loader.so")` (unversioned,
  `gpu_mem_hook_init`) while `libmpi` links `libze_loader.so.1`. The PPA ships only `.so.1`, so the
  dlopen loads the system loader as a second copy. Every MPI program (also a plain MPI hello)
  then segfaults at exit in `loader::context_t::~context_t` → `dlclose`. `env.sh` puts an unversioned
  `install/ze-loader-link/libze_loader.so` → PPA `libze_loader.so.1` on `LD_LIBRARY_PATH`. Seen on
  both anbmg-c01 and anbmg-c02.
- Defaults: `MPICH_BUILD=build/mpich-bmg`, `I_SHMEM_AOT_DEVICE_TYPES=xe2`, `GPUS=0,1`.

Build MPICH with native BMG kernels. yaksa's SPIR-V path hard-codes `ocloc -device skl`
(`src/backend/ze/pup/Makefile.mk`), which PPA `ocloc` 26.27 no longer supports. Also drop the PVC
stepping:

```bash
JOBS=64 bash ~/shmem-workspace/build/build-mpich.sh --enable-ze-native=bmg --enable-ze-revision-id=-1 \
    --with-ze-include=$(pkg-config --variable=includedir level-zero)
ISHMEMY499_WORKAROUND=0 BUILD_UNIT_TESTS=ON JOBS=64 I_SHMEM_SRC=<worktree> \
    bash ~/shmem-workspace/build/build-ishmem-mpich.sh
```

Results on anbmg-c01 (scripts: `build/mpich_bmg_eval.sh`, `build/mpich_bmg_run.sh`, `build/mpich_bmg_diag*.sh`):
- `main` @ `02356b5f` without the workaround: `fatal error: 'mpi.h' file not found` (ISHMEMY-499
  reproduced). The branch without the workaround builds, with `-I<mpich>/include` and
  `-DMPICH_SKIP_MPICXX`, and no warnings from MPICH headers.
- **Branch bug (fixed in `d6b96635`, 2026-12-03):** at `7bbf97be`, `ishmem.pc`/`ishmem-shared.pc` said
  `Requires: impi`. `find_file(_ISHMEM_MPI_H mpi.h HINTS ${MPI_CXX_INCLUDE_DIRS})` searches
  `CMAKE_PREFIX_PATH` (oneAPI sets it to its root) before `HINTS`, so it found Intel MPI's `mpi.h`.
  `d6b96635` uses `PATHS ... NO_DEFAULT_PATH` (and `unset()` first: `set(var "")` makes `find_file`
  skip the search).
- Examples: 1, 2, 4, 5 and 6 pass; `3_library_apis` times out (AMOs, see below); `7_uid` under `mpiexec`
  prints "WORLD_SIZE environment variable not set!" (it is launcher-free, §4).
- Unit suite (2 PEs, `ishmrun`, 90 s timeout): **124/185** (1 skipped, 60 failed; Intel MPI on BMG
  gets 177/183). Every failure is in MPICH. BMG has no peer-to-peer atomics, so every device AMO,
  signal and wait goes through the host proxy into MPICH's RMA atomics. That makes the PVC issues
  far more common:
  - `MPI_Fetch_and_op` segfault (from `host_proxy_thread`): `amo_*`, `int_amos*`, and the wait and
    signal tests built on them (timeouts);
  - `mpl_gpu_ze.c:707: close_handle: Assertion 'ret != -1'`: `signal_own_pe`,
    `signal_wait_until_{device,host}`;
  - `MPL_gpu_fast_memcpy failed` / `mmap failed`: `ibput-*`, `ibget-*`;
  - `inscan`/`exscan` `device` and `on_queue`: timeouts.

## 6. CRI (hq-cri-d32-c, 0x674f): differences and results

`env.sh` detects `hq-cri*` hosts (measured 2026-12-02/03 UTC, `fix/mpi-discovery-mpich` @ `7bbf97be`,
MPICH `be5b93a132`, oneAPI 2026.2 compiler, libfabric 2.6 from `/opt/intel/oneapi/libfabric`):
- **Clean env required.** Shells on this node usually already ran oneAPI `setvars.sh`: Intel MPI is on
  `PATH`, `LD_LIBRARY_PATH` and `C_INCLUDE_PATH`/`CPLUS_INCLUDE_PATH`. `env.sh` only unsets
  `I_MPI_ROOT`, so Intel MPI's `mpi.h` would hide ISHMEMY-499 and leak into the MPICH build. Run the
  build scripts under `env -i HOME=$HOME USER=$USER PATH=/usr/local/bin:/usr/bin:/bin`; `env.sh`
  now warns when it finds Intel MPI paths.
- **libfabric provider:** `env.sh` sets `FI_PROVIDER=verbs` (comes up as `verbs;ofi_rxm`); `shm`
  gives the same results. `mlx` fails `MPI_Init` even for a plain MPI hello
  (`fi_getinfo: provider mlx returned -61`; no `MPIR_CVAR_CH4_OFI_ENABLE_*` setting helps), and the
  abort then hangs until killed. Unset, MPICH falls back to `sockets`.
- **IBGDA on** (node rule): pass `-DENABLE_IBGDA=ON -DISHMEM_IBGDA_NIC_VENDOR=MLX5`; it overrides the
  script's `-DENABLE_IBGDA=OFF`. Runs use `ISHMEM_IB_ENABLE_IBGDA=1 ISHMEM_ENABLE_GPU_IPC=0`.
- Defaults: `MPICH_BUILD=build/mpich-cri`, `I_SHMEM_AOT_DEVICE_TYPES=0x674f`, `GPUS=6,7`; the CRI
  settings from `~/setup-env.sh` without the Intel MPI ones and without `UseKmdMigration=1` (hangs
  shared-USM writes on GPUs 5-7).

```bash
cd ~/shmem-workspace
CLEAN="env -i HOME=$HOME USER=$USER PATH=/usr/local/bin:/usr/bin:/bin"
$CLEAN JOBS=64 bash build/build-mpich.sh --enable-ze-native=cri --enable-ze-revision-id=-1   # ~7 min
$CLEAN ISHMEMY499_WORKAROUND=0 RUN_EXAMPLES=0 BUILD_UNIT_TESTS=ON JOBS=64 \
    I_SHMEM_SRC=$PWD/repos/ishmem-mpich-fix I_SHMEM_BUILD=$PWD/build/ishmem-mpich-fix \
    I_SHMEM_INSTALL=$PWD/install/ishmem-mpich-fix bash build/build-ishmem-mpich.sh \
    -DENABLE_IBGDA=ON -DISHMEM_IBGDA_NIC_VENDOR=MLX5 -DISHMEM_HOST_LINK_TYPE=SHARED -DBUILD_PERF_TESTS=ON
R=.claude/skills/mpich-test/run-cri.sh   # clean env itself; GPUs 6,7 / mlx5_6,7 / NUMA 1 by default
I_SHMEM_SRC=$PWD/repos/ishmem-mpich-fix $R examples build/ishmem-mpich-fix examples
$R unit  build/ishmem-mpich-fix unit           # 90 s per test
$R perf  build/ishmem-mpich-fix perf -V -E 'fcollect_bw|ring_allgather'   # -V: keep the numbers
ISHMRUN_GPUS=0,1 NUMA_NODE=0 FI_PROVIDER=shm $R unit-01-shm build/ishmem-mpich-fix unit
```

`ocloc` accepts `-device cri`, so yaksa builds native CRI kernels (`yaksa(seq(depth=2) ze(cri))`).

Results (results and logs in `mpich-cri-results/`):
- `main` @ `02356b5f` without the workaround: `runtime_mpi.cpp:12: fatal error: 'mpi.h' file not
  found` (ISHMEMY-499). The branch builds without it: `-I<mpich>/include -DMPICH_SKIP_MPICXX`, both
  `.pc` files `Requires: mpich`, no MPI warnings. At `7bbf97be` this held only because a clean env has no
  Intel MPI in `CMAKE_PREFIX_PATH` (section 5); `d6b96635` gets `mpich` with `setvars.sh` loaded too.
- Examples (GPUs 0,1 and 6,7; verbs and shm): 1-6 pass, `7_uid` "WORLD_SIZE environment variable
  not set!" (launcher-free, section 4). `ISHMEM_DEBUG=1` shows the IBGDA DEVX RC QPs (GPU 0 <-> mlx5_0).
- Unit suite (2 PEs, GPUs 0,1, IPC=0): **188/196** with both verbs and shm. Timeouts:
  `alltoall-device` ("FAIL return value <garbage>" at every size), `collect-device`,
  `collect-on_queue`, `exscan-device`, `fcollect-device`, `inscan-device` (`DEVICE_LOST`),
  `team_node`, `team_shared`. Earlier Intel MPI runs on this node pass all 8, but none recorded
  IPC=0, so it is not yet known whether MPICH or IPC=0 causes them.
- Perf (`-L perf`, GPUs 6,7): 15/17. `fcollect_bw`: `DEVICE_LOST`, 900 s timeout (Intel MPI runs with
  IPC=0 also fail it, after a few sizes). `ring_allgather_ibgda`: ctest passes `-m 512` < `-n 1024`
  (fails the same way with Intel MPI). Put tests (ctest sizes, up to 512 B): `put_bw` 11.3-11.9 us,
  344 MB/s; `put_nbi_bw` 2.8-3.1 us, 1341 MB/s; `put_nbi_bw_scaling(_qp)` 1.06/1.07 GB/s peak,
  2.06/2.09 MOPS at 8 B; `put_nbi_multi_wg` (8 WG) 990 MB/s, data verified.
- **The timeouts leave D-state processes** (`uverbs_dmabuf_fd_destroy_uobj`) that stay until a
  reboot, on GPUs 0,1 and 6,7 alike. Run only the tests you need (`-R`/`-E`), check
  `<label>/stuck.txt` after each run, and exclude the timed-out tests from reruns.

### Socket binding on CRI (`socket.sh`, 2026-12-11)

`SOCKET=0|1 run-cri.sh ...` (or `socket.sh <0|1> <cmd>`) keeps every PE on one socket: GPUs 0,2 / mlx5_0,2
(socket 0) or 4,6 / mlx5_4,6 (socket 1), `numactl -N s -m s`, `ishmrun -c` (plain `ishmrun` CPU binding puts
rank 1 on the other socket). `CRI_DEVS`/`CRI_NICS` override; it rejects GPUs/NICs of the other socket. With
`FI_PROVIDER=verbs` it sets `FI_VERBS_DEVICE_NAME` per rank. Same shim design as sunspot-default `socket.sh`.

### shm + GPU IPC, IBGDA off (2026-12-11)

CRI has no device atomics, so device AMOs go through the host proxy into MPI RMA on the GPU heap, where
MPI's GPU copy deadlocks against the spinning ishmem kernel (Intel MPI too). MPICH also segfaults on host
AMOs (`MPIR_SUM`) and asserts in `close_handle` with the default `drmfd` handles. Run with
`ISHMEM_ENABLE_ACCESSIBLE_HOST_HEAP=1` (**ishmem then disables IPC**, so this is really shm with IPC off; the IPC-on
case still deadlocks, also with Intel MPI) (`MPIR_CVAR_CH4_IPC_ZE_SHAREABLE_HANDLE=pidfd` fixes the assertion without it,
but is not needed with it): examples 1-6 and a 13-test unit subset pass (full suite: v5.0.2 208/210, `aurora_test` 209/210, `shm-ipc-full/SUMMARY.md`), with `aurora_test` `be5b93a132` and with
v5.0.2 (`2597fa69b7`, `install/mpich-5.0.2`; no `close_handle` assertion, base subset 9/13 vs 8/13). Details:
`mpich-cri-results/runs/shm-ipc/SUMMARY.md`, `shm-ipc-5.0.2/SUMMARY.md`. Building another MPICH under `env -i` loses the
proxy: init its submodules first with `git submodule update --init --reference ../mpich/modules/<m> modules/<m>`.
