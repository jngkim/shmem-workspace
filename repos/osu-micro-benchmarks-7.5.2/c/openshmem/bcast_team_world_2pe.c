/*
 * Minimal reproducer for CraySHMEMX stride=2 bug with SHMEM_TEAM_WORLD broadcast.
 *
 * Run with exactly 2 PEs:  oshrun -n 2 ./bcast_team_world_2pe
 *
 * Expected: all roots pass.
 * Bug: CraySHMEMX translates TEAM_WORLD to PE_start=0 PE_stride=2 PE_size=2,
 *      which excludes PE 1 and aborts.
 */

#include <stdio.h>
#include <shmem.h>

int main(void)
{
    shmem_init();

    int me   = shmem_my_pe();
    int npes = shmem_n_pes();

    if (npes != 2) {
        if (me == 0)
            fprintf(stderr, "SKIP: requires exactly 2 PEs (got %d)\n", npes);
        shmem_finalize();
        return 77;
    }

    long src = me;
    long dst = -1;
    int errors = 0;

    /* Test each PE as root */
    for (int root = 0; root < npes; root++) {
        dst = -1;
        shmem_barrier_all();

        if (me == 0)
            printf("broadcast root=%d ... ", root);
        fflush(stdout);

        shmem_long_broadcast(SHMEM_TEAM_WORLD, &dst, &src, 1, root);

        /* All PEs should have received root's value */
        long expected = root; /* src = me on the root PE */
        if (dst != expected) {
            fprintf(stderr, "PE %d: root=%d expected dst=%ld got dst=%ld\n",
                    me, root, expected, dst);
            errors++;
        }

        shmem_barrier_all();
        if (me == 0)
            printf("%s\n", errors ? "FAIL" : "pass");
    }

    shmem_finalize();
    return errors != 0;
}

