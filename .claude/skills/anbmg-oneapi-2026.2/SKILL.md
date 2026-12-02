---
name: anbmg-oneapi-2026.2
description: Build and test Intel SHMEM on the anbmg Slurm cluster (Arc B-series GPUs, anbmg-c01/c02) with oneAPI 2026.2 from /home/sys_shmem/intel/oneapi/2026.2 (DPC++ 2026.2.0, Intel MPI 2021.19, libfabric 2.6.13) instead of the default 2026.0. Thin layer over the anbmg-default skill, with the same build options, tests and BMG settings, and separate build/install trees (build/ishmem-2026.2). Use when asked to build or test ishmem with oneAPI 2026.2, compare 2026.2 against 2026.0, or use the oneAPI 2026.2 libfabric (e.g. the SOS bundle work, task 0015).
---

# Intel SHMEM on anbmg with oneAPI 2026.2

Everything in the **anbmg-default** skill applies: compute nodes through Slurm, `sinfo`/`squeue` before
you submit, the PPA GPU runtime, `ISHMEM_ENABLE_DEVICE_ATOMICS=0` (never 1 on BMG), cmake options, test
names, and the smoke test before a full suite. Read that skill for those details. This skill changes only
the toolchain and the default paths.

| What | Value |
|---|---|
| oneAPI root | `/home/sys_shmem/intel/oneapi/2026.2` (unified layout: `bin/`, `lib/`, no `mpi/` or `compiler/`) |
| Env script | `/home/sys_shmem/intel/oneapi/2026.2/oneapi-vars.sh` |
| Toolchain | DPC++ 2026.2.0, Intel MPI 2021.19.0 (`I_MPI_ROOT` = the oneAPI root), libfabric 2.6.13 (`lib/prov/`: shm, tcp, mlx, ucx, ...; no cxi) |
| Source | `~/shmem-workspace/repos/ishmem` (same as default) |
| Build tree | `~/shmem-workspace/build/ishmem-2026.2` |
| Install | `~/shmem-workspace/install/ishmem-2026.2` |

## Scripts

`K=~/shmem-workspace/.claude/skills/anbmg-oneapi-2026.2`

- `$K/build.sh [extra -D args]`: runs `anbmg-default/build.sh` with oneAPI 2026.2 and the 2026.2 trees.
  It takes the same env overrides (`ISHMEM_SRC`, `ISHMEM_BUILD`, `ISHMEM_INSTALL`, `RUNTIME`,
  `BUILD_UNIT_TESTS`, `SLURM_TIME`, `SRUN_ARGS`, ...).
- `$K/srun.sh <command>`: runs one command on a compute node with the 2026.2 environment.
- `source $K/env.sh`: for an interactive `srun --pty` shell. It warns if `I_MPI_ROOT` ends up outside 2026.2.
- `oneapi.sh` holds the 2026.2 selection (`ONEAPI_VARS`, `ONEAPI_FORCE=1`). Override the root with
  `ONEAPI_ROOT_2026_2`.

How it works: `anbmg-default/env.sh` normally sources oneAPI 2026.0 only when `icpx` or `I_MPI_ROOT` is
missing. With `ONEAPI_FORCE=1` it always sources `$ONEAPI_VARS --force`. srun forwards both variables
to the compute node. Don't mix trees: a build configured with 2026.0 (`build/ishmem`) must run with
2026.0, and `build/ishmem-2026.2` with 2026.2.

## Build and test

```bash
K=~/shmem-workspace/.claude/skills/anbmg-oneapi-2026.2
B=~/shmem-workspace/build/ishmem-2026.2 S=~/shmem-workspace/repos/ishmem
$K/build.sh                                                    # ~4 min with unit tests
$K/srun.sh bash -c "
  timeout 120 mpiexec -n 2 $S/scripts/ishmrun $B/examples/1_helloworld &&
  ctest --test-dir $B/test/unit --timeout 60 -j1 --output-on-failure"
```

Batch the build and tests into one job when you can: `$K/srun.sh bash -c "$K/build.sh && ..."`.
`build.sh` detects that it is already inside a job.

Check the toolchain after you configure:

```bash
grep -E 'CMAKE_CXX_COMPILER:|MPI_DIR' $B/CMakeCache.txt    # should point into /home/sys_shmem/intel/oneapi/2026.2
$K/srun.sh bash -c 'ldd '$B'/examples/1_helloworld | grep -E "mpi|sycl|fabric"'
```

## Baseline

2026-11-04, `main` @ `ad7ac907`, anbmg-c01, B60, PPA L0 1.15.39122, oneAPI 2026.2 (`CMAKE_CXX_COMPILER` and
`MPI_DIR` both under `/home/sys_shmem/intel/oneapi/2026.2`): **177/183** pass. That's the 5 known 2026.0
failures (see anbmg-default: `amo_compare_swap-2`, `amo_compare_swap_nbi-2`, `int_amos-2`,
`int_amos_host_compare_swap-2`, and a timeout in `int_wait_until_all_device-2`) plus one flaky failure:

- `int_amos_host-2` timed out once: PE 1 got `ZE_RESULT_ERROR_DEVICE_LOST` from `zeCommandListAppendMemoryCopy`
  in `ishmemi_copy`. Three reruns alone under 2026.2 passed, and the GPUs stayed visible afterwards. If it
  comes back, check `sycl-ls`; a device-lost error can leave a node with no Level Zero GPUs.

The suite took 781 s, against 559 s with 2026.0. Most of the difference is `reduce_*-on_queue-2`, about 21 s
each against about 4 s. Run alone, `reduce_sum --test_modes on_queue` took 6 s against 4 s, so the suite
numbers aren't a measured regression yet.
