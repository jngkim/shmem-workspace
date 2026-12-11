---
name: sunspot-default
description: Build Intel SHMEM with the default (non-IBGDA, MPI runtime) configuration on the Sunspot PBS cluster (ALCF, login nodes sunspot-uan-*, compute nodes x19*: 6x PVC = 12 tiles, Slingshot/CXI) using the Sunspot default modules (oneapi/release/2026.1.0, mpich/prd/5.0.0.aurora_test, libfabric/2.7.0, cray-pals/1.9.2), and run tests. Builds and tests run on compute nodes through non-interactive PBS jobs (`qsub -A Intel-Punchlist -l nodes=1 -l filesystems=home`, 30 min, at most 4 jobs at once). Covers build.sh, the 1_helloworld smoke test, ctest unit/perf suites, and running a single test binary via ishmrun. Use when asked to build ishmem, rebuild after a source change, or run unit/perf tests on Sunspot/Aurora. For IBGDA builds use the ibgda-test skill instead.
---

# Build Intel SHMEM (default, non-IBGDA) on Sunspot and run tests

Sunspot runs PBS Pro (default queue `workq`). GPUs and the PALS launcher daemons exist only on
compute nodes, so tests must run there. Launching from the login node with `mpiexec --hosts` fails.

- Interactive (for the user): `qsub -A Intel-Punchlist -I -l nodes=1 -lfilesystems=home -l walltime=0:30:00`,
  then `source ~/shmem-workspace/.claude/skills/sunspot-default/env.sh` and run the commands below directly.
- Non-interactive (for Claude, since the Bash tool has no pty, so never use `-I`): `qrun.sh <command>`
  submits `qsub -A Intel-Punchlist -l nodes=1 -l filesystems=home -l walltime=0:30:00 <script>`. It waits for the job,
  prints the job log, and returns the command's exit code. Output appears only when the job ends,
  so run long jobs in the background.

Job rules:
- Default walltime is **30 minutes** (`PBS_WALLTIME`), enough for a build or for basic tests. Ask before
  requesting more time (for example for the full unit suite).
- Several jobs can run at once, but **no more than 4** (`PBS_MAX_JOBS=4`) of the user's queued, running or
  held jobs, interactive ones included. Before each submit, `qrun.sh`/`hold.sh` take a lock and wait until
  a slot is free, so parallel calls are safe. Check with `qstat -u $USER`.
- The job does not inherit the login shell's environment. `qrun.sh` forwards exported `ISHMEM_*` (except the
  module's `ISHMEM_ROOT`), `SOS_*`, `SUNSPOT_*`, `UNIT_*`, `BUILD_*`, `RUNTIME`, `JOBS`, `OUT`, `MODULE_RESET`,
  `WORKSPACE_ROOT`, and the names in `QRUN_ENV` (for example `QRUN_ENV="FI_LOG_LEVEL FI_CXI_RX_MATCH_MODE"`).
  Module variables are not forwarded, because `env.sh` resets the modules.
- Logs and job scripts are kept in `~/shmem-workspace/results/pbs/` (`PBS_LOG_DIR`).
- Other env: `PBS_ACCOUNT` (default `Intel-Punchlist`), `PBS_QUEUE` (default server default `workq`),
  `QSUB_ARGS` (extra qsub options).

### Holding a node for iterative work

Queueing a job for every command is slow. To keep a node for a while:

```bash
S=~/shmem-workspace/.claude/skills/sunspot-default
read JOB NODE < <($S/hold.sh)          # sleeping job; prints "<jobid> <node>" once ssh works
PBS_JOB=$JOB $S/qrun.sh <command>      # ssh to $NODE, cd to $PWD, source env.sh, run
qdel $JOB                              # release it when done (counts toward the 4-job limit)
```

`hold.sh` waits for `substate 42`. In substate 41 (prologue) `exec_host` is already set, but pam rejects ssh.
`PBS_NODE=<host>` works the same way for a node from an interactive job the user started.
`/tmp` is node-local.

## 1. Environment (`env.sh`)

- `module reset` loads the Sunspot system defaults (`$LMOD_SYSTEM_DEFAULT_MODULES`): `oneapi/release/2026.1.0`
  (gcc/14.3.0), `mpich/prd/5.0.0.aurora_test.87e2045`, `libfabric/2.7.0`, `cray-pals/1.9.2`,
  `cray-libpals/1.9.2` (verified 2026-12-10; on 2026-12-07 the defaults were still `libfabric/2.3.1` and
  `cray-pals`/`cray-libpals` `1.8.0`. `/opt/cray/libfabric/2.3.1` was removed from the system on 2026-12-08). Then `module load cmake`
  (3.31.11). Set `MODULE_RESET=0` to keep the current modules.
  Lmod is initialized from `/usr/share/lmod/lmod/init/bash` when `module` is missing (ssh sessions).
- The mpich module was built with libfabric 2.3.1 and still prepends `/opt/cray/libfabric/2.3.1/lib{,64}` (and has it in
  libmpi's RPATH). `env.sh` strips every `/opt/cray/libfabric/<ver>` entry except the loaded libfabric module's from
  `LD_LIBRARY_PATH`, `LIBRARY_PATH`, `PATH`, `PKG_CONFIG_PATH`, `MANPATH` and `CPATH`.
- `install/sos` (external SOS from `repos/SOS` branch `fix-scan-hmem-device-buffers` = 4aa91d7f + 2 commits, used with
  `-DENABLE_OPENSHMEM=ON -DSHMEM_DIR=...` and `ISHMEM_SHMEM_LIB_NAME=.../install/sos/lib/libsma.so`) must include the
  FI_HMEM endpoint-caps fix (61231472); without it, CXI memcpy()s device pointers and exscan/inscan/ibput on device
  buffers segfault under `ISHMEM_RUNTIME=OPENSHMEM`. It is rebuilt (and the fix checked) by
  `~/shmem-workspace/.claude/skills/sunspot-default/rebuild-sos.sh` (`qrun.sh .../rebuild-sos.sh`) against the loaded libfabric module. An SOS built against
  another libfabric warns `OFI version mismatch: built X, cur. Y` at init.
- `CLUSTER=sunspot`. On compute nodes `~/shmem-workspace/config.sh` otherwise detects `unknown` and sets
  `SHMEM_OFI_PROVIDER=shm`.
- PVC: `ZE_FLAT_DEVICE_HIERARCHY=FLAT` (12 tiles = 12 devices; `ishmrun` pins one per PE using
  `PALS_LOCAL_RANKID`), `ZE_ENABLE_PCI_ID_DEVICE_MAPPING=1`, `EnableImplicitScaling=0`, `NEOReadDebugKeys=1`.
- `ISHMEM_RUNTIME=MPI` (respects a caller override), `ISHMEM_MPI_LIB_NAME=$MPI_ROOT/lib/libmpi.so` (the default MPICH).
  This is upstream MPICH (ch4:ofi), not Intel MPI, so `I_MPI_*` settings do nothing.
- `repos/ishmem/scripts` is put on `PATH` (`ishmrun`).

## 2. Build

```bash
~/shmem-workspace/.claude/skills/sunspot-default/build.sh [extra -D cmake args]
```

From the login node it re-runs itself on a compute node through `qrun.sh` (30 min job). To build on the
current node instead, set `BUILD_ON_COMPUTE=0`. If a job hits the walltime (`=>> PBS: job killed: walltime`),
re-run `build.sh`: it resumes incrementally. The login node has 52 cores and the same modules, but it is shared.
With `PBS_JOB=<held job>`, the build goes to that node over ssh.

```
-DCMAKE_C_COMPILER=icx -DCMAKE_CXX_COMPILER=icpx -DCMAKE_BUILD_TYPE=RelWithDebInfo -DCMAKE_CXX_EXTENSIONS=OFF
-DENABLE_MPI=ON -DMPI_DIR=$MPI_ROOT -DISHMEM_DEFAULT_RUNTIME=mpi -DENABLE_OPENSHMEM=OFF
-DBUILD_UNIT_TESTS=$BUILD_UNIT_TESTS -DBUILD_PERF_TESTS=ON -DBUILD_EXAMPLES=ON
-DCTEST_LAUNCHER=mpi -DENABLE_IBGDA=OFF -DISHMEM_AOT_DEVICE_TYPES=xe-hpc
```

| What | Path |
|---|---|
| Source | `~/shmem-workspace/repos/ishmem` (`ISHMEM_SRC`) |
| Build tree | `~/shmem-workspace/build/ishmem-sunspot` (`ISHMEM_BUILD`) |
| Install | `~/shmem-workspace/install/ishmem-sunspot` (`ISHMEM_INSTALL`) |

- `build/ishmem`, `build/latest`, `build/ishmem-mpich` and `install/ishmem*` are older, separate SOS/MPICH setups.
  Don't point this skill at them. For a variant, set `ISHMEM_BUILD`/`ISHMEM_INSTALL` to a new `build/<name>`.
- PBS jobs get `select=1:ncpus=1`, so `OMP_NUM_THREADS=1`, which makes plain `nproc` print **1** (the cpuset
  still allows 204 CPUs). `build.sh` uses `env -u OMP_NUM_THREADS nproc`. Do the same in any `make -j`/`cmake --build -j`
  you run by hand: always pass `-j` explicitly (bare `-j` = unlimited is fine).
- Env: `JOBS` (default `env -u OMP_NUM_THREADS nproc`), `BUILD_UNIT_TESTS` (default `ON`; `OFF` builds much faster), `RUNTIME`
  (`mpi` by default; `sos` = bundled SOS with `SOS_PROVIDER` defaulting to `cxi`, on branches with `third_party/sos`;
  see florence-default section 4 for `SOS_MPI`, `SOS_FLAGS`, `SOS_FLAGS_EXTRA`).
- Logs: `$ISHMEM_BUILD/{configure,build,install}.log`. On failure, grep `build.log` for `error:`.
- After a source change an incremental build is enough: `qrun.sh cmake --build ~/shmem-workspace/build/ishmem-sunspot -j`.
  Re-run `build.sh` only when cmake options change.

## 3. Run tests

`B=~/shmem-workspace/build/ishmem-sunspot`, `S=~/shmem-workspace/repos/ishmem`,
`R=~/shmem-workspace/.claude/skills/sunspot-default/qrun.sh`. In an interactive job, source `env.sh`
and drop the `$R` prefix. From the login node, put a dependent sequence in one job with `$R bash -c '...'`
rather than queueing one job per command. Independent runs can go to concurrent jobs (4 at most),
for example `unit-sockets.sh -R <regexA>` and `unit-sockets.sh -R <regexB>` on two nodes.

Run the smoke test first. If it fails, every unit test will fail too:

```bash
$R ~/shmem-workspace/.claude/skills/sunspot-default/smoke.sh   # 2 and 12 PEs, then 2 PEs per socket
$R bash -c "mpirun -n 2 $S/scripts/ishmrun $B/examples/1_helloworld"   # by hand
```
`smoke.sh` reads `ISHMEM_BUILD`/`ISHMEM_SRC`, so it works for other trees. Each line ends with `### smoke ...: rc=N`.

### Unit tests: two halves on two sockets, one card per PE (preferred)

All 178 unit tests use 2 PEs. A node has 2 sockets with 3 cards each, so the suite runs as two concurrent
ctest halves on one node. Each PE gets **tile 0 of a distinct card local to its socket**, never two
tiles of the same card. Topology (verified with PCI addresses, FLAT devices `2k`,`2k+1` = card `k`):

| Socket | Cards (PCI) | FLAT devices used | NICs |
|---|---|---|---|
| 0 | `0000:{18,42,6c}:00.0` | 0, 2, 4 | cxi0-3 |
| 1 | `0001:{18,42,6c}:00.0` | 6, 8, 10 | cxi4-7 |

```bash
$R ~/shmem-workspace/.claude/skills/sunspot-default/unit-sockets.sh [extra ctest args, e.g. -R put_nbi]
# logs: ~/shmem-workspace/results/unit-sockets/<date-time>/socket{0,1}.{log,xml}
```

- `socket.sh <0|1> <command>` runs any command this way, e.g. `socket.sh 1 mpirun -n 2 ishmrun ./put_nbi`.
  It puts `socket/mpirun` first on `PATH`. The shim replaces the `ishmrun` launcher (which ctest's
  `scripts/ctest/mpi_wrapper` uses) with `socket/bind.sh`. That script sets `ZE_AFFINITY_MASK` from
  `PALS_LOCAL_RANKID` and runs `numactl -N s -m s <the same ishmrun> -n <exe>` (the ishmrun path that ctest passes, i.e. from the build's own source tree; `ishmrun` from PATH otherwise).
- Plain `ishmrun` with 2 PEs on a full node puts PE 0 on device 0 (socket 0) and PE 1 on device 6 (socket 1),
  so traffic crosses sockets. Socket mode keeps both PEs on one socket.
- `SUNSPOT_DEVS=0,1` overrides the device list (for example to test two tiles of one card on purpose);
  `SUNSPOT_BIND_VERBOSE=1` prints each PE's binding.
- Both halves share `$B/test/unit/Testing/Temporary/LastTest.log`. Use the per-socket logs instead.

### Other ways to run

```bash
ctest --test-dir $B/test/unit -N                                   # list (fine on the login node)
ctest --test-dir $B/test/unit -R put_nbi --output-on-failure       # subset by regex
ctest --test-dir $B/test/unit -R '^put_nbi-device-2$' --output-on-failure   # exact test
ctest --test-dir $B/test/unit --timeout 120 -j1 --output-on-failure # full unit suite (more than 30 min: split it)
ctest --test-dir $B/test/performance -L perf                       # perf tests
mpirun -n 2 $S/scripts/ishmrun $B/test/unit/put_nbi --test_modes device --csv   # single binary
```

`CTEST_LAUNCHER=mpi` runs `mpirun -n <npes> ishmrun <exe>`, and `mpirun` here is PALS. Test names are
`<exe>-<mode>-<npes>` (modes are `testmode_t` in `test/include/ishmem_tester.h`) or `<exe>-<npes>`.

Known MPICH (aurora_test) problems. These are not ishmem regressions; see memory `ishmem-ibget-device-hang-cray-mpich`:
- `ibget-device/on_queue`, `inscan-device/on_queue`, `wait_until-on_queue`, `wait_until_all-on_queue` time out.
  A resident GPU kernel blocks MPICH's yaksa Level-Zero path (`MPI_Get` of 100000 B or more, `MPI_Accumulate`,
  `MPI_Scan`). Workaround: `ISHMEM_ENABLE_ACCESSIBLE_HOST_HEAP=1 ISHMEM_ENABLE_DEVICE_ATOMICS=0`.
- Killing a process whose kernel spins forever can wedge a GPU, after which every L0 init hangs, even
  `mpirun -n 1 hostname`. Check each GPU with `ZE_AFFINITY_MASK=$d timeout 15 sycl-ls`. Prefer a fresh job over reusing that node.

Debugging: on a held node, `ssh $NODE`, then `source env.sh`, and use `gdb-oneapi` with `INTELGT_AUTO_ATTACH_DISABLE=1`.

## Baseline (2026-11-08, ishmem 4d2b9fd3, default modules)

- `build.sh` (unit tests ON) finishes in one 30 min job with `-j204`. A serial `-j1` build does not.
- `1_helloworld` with 2 and 12 PEs: pass.
- `ctest -R 'put_nbi|^get-|barrier|sync'` (10 of 178 unit tests: barrier, get-*, put_nbi-*, int_put_nbi_device, sync,
  all with 2 PEs): 100% pass in 26 s.
- `unit-sockets.sh` (full suite, 178 tests, 2 halves of 89 on 2 sockets, one card per PE, timeout 120 s):
  one job, about 12.5 min. 170/178 pass. Socket 0: 3 failures, socket 1: 5 failures.
  - 6 known MPICH yaksa timeouts: `ibget-device`, `ibget-on_queue`, `inscan-device`, `inscan-on_queue`,
    `wait_until-on_queue`, `wait_until_all-on_queue`.
  - 2 intermittent: `int_iput_on_queue-2` (timeout) and `put-host_device_device-2` (failed in 2 s with no output).
    Each passed 9 of 9 reruns (socket 0, socket 1 and default `ishmrun`, 3 times each). Rerun before treating them as regressions.
- Bundled SOS (`sos/bundled` snapshot, branch `sunspot/sos-bundled`; see `results/ishmem-sos/RECORD.md`):
  `RUNTIME=sos SOS_PROVIDER=cxi SOS_MPI=ON BUILD_UNIT_TESTS=OFF` builds in one job. `smoke.sh` passes with
  `ISHMEM_RUNTIME=OPENSHMEM` (SOS over cxi; PE 0 uses cxi0, PE on device 6 uses cxi5) and with `ISHMEM_RUNTIME=MPI`.
  `env.sh` defaults `ISHMEM_RUNTIME=MPI`, so set `ISHMEM_RUNTIME=OPENSHMEM` to exercise SOS.
- Full unit suite on the sos/bundled snapshot (`build/ishmem-sos-sos`, SOS + MPI, 184 tests): `ISHMEM_RUNTIME=OPENSHMEM`
  184/184. `ISHMEM_RUNTIME=MPI` 174/184: the 6 known yaksa timeouts, plus `int_amos_host-2` and
  `int_amos_host_compare_swap-2` (SIGSEGV in MPICH `MPIR_SUM`/`MPIR_Compare_equal`: a host AMO on the GPU heap, also
  on main; pass with `ISHMEM_ENABLE_ACCESSIBLE_HOST_HEAP=1 ISHMEM_ENABLE_DEVICE_ATOMICS=0`), plus intermittent
  `put_nbi-on_queue-2` (also fails about 15% on main: 6/40) and `wait_until_some_vector-on_queue-2`.
- MPI-OFF build (`RUNTIME=sos SOS_MPI=OFF -DENABLE_PMI=ON`, `build/ishmem-sos-pmi-nompi`): SOS and the PMI runtime use
  PMI-1 simple (`PMI_FD`/`PMI_PORT`). **PALS cannot launch it**: PMIx by default; `--pmi=cray` or `PALS_PMI=pmi` gives Cray PMI
  without `PMI_FD`. Every PE then silently comes up as a singleton. Use Intel MPI Hydra:
  `SUNSPOT_LAUNCHER=hydra` with `socket.sh` / `unit-sockets.sh` (`mpiexec.hydra -bootstrap fork`; CXI works).
  Unit results: OPENSHMEM 182/184 (2 intermittent). PMI 154/184: 28 tests need ops the PMI runtime reports as `unsupported`
  (host wait_until*/test*, inscan/exscan), and `put-device-2` gives stale data intermittently.
