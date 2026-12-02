---
name: mpich-test
description: Build MPICH (ch4:ofi with Level Zero) and Intel SHMEM with MPICH as the MPI runtime (ISHMEMY-499), on PVC (tpi-dnp03), and run the examples or unit tests under MPICH's mpiexec. Covers build-mpich.sh, build-ishmem-mpich.sh, the env (no Intel MPI in the path), the ISHMEMY-499 CMake workaround and how to show the failure without it, GPU pinning with gpu-bind.sh, and what is expected not to work (7_uid, pkg-config). Use when asked to build or test ishmem with MPICH, rebuild MPICH after a pull, or check a fix for MPI discovery. For Intel MPI builds use default-test.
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

- Configure: `ch4:ofi`, `--with-ze`, `--enable-ze-native=pvc`, `CC=icx CXX=icpx FC=ifx`.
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
- **Branch bug:** `ishmem.pc`/`ishmem-shared.pc` still say `Requires: impi`.
  `find_file(_ISHMEM_MPI_H mpi.h HINTS ${MPI_CXX_INCLUDE_DIRS})` searches `CMAKE_PREFIX_PATH` (oneAPI
  sets it to its root) before `HINTS`, so it finds Intel MPI's `mpi.h`. `PATHS ... NO_DEFAULT_PATH`
  finds MPICH's (checked with `cmake -P`).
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
