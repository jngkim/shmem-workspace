// Data check for GPU-direct MPI on small (driver-pooled) device allocations.
// Rank 0 allocates NBUF device buffers of each size, fills buffer i with a pattern
// unique to (size, i, byte), and sends them; rank 1 receives into its own small
// device buffers and verifies every byte on the host. A wrong DMA-BUF offset makes
// the NIC read or write a neighbouring allocation in the same pool object.
#include <mpi.h>
#include <sycl/sycl.hpp>
#include <cstdio>
#include <cstdint>
#include <vector>

static inline uint8_t pat(size_t size, int i, size_t b, int round)
{
    return (uint8_t)(size * 131 + i * 17 + b * 7 + round * 29 + 1);
}

int main(int argc, char **argv)
{
    MPI_Init(&argc, &argv);
    int rank, nranks;
    MPI_Comm_rank(MPI_COMM_WORLD, &rank);
    MPI_Comm_size(MPI_COMM_WORLD, &nranks);
    if (nranks != 2) {
        if (rank == 0) fprintf(stderr, "needs 2 ranks\n");
        MPI_Abort(MPI_COMM_WORLD, 1);
    }

    sycl::queue q{sycl::gpu_selector_v, sycl::property::queue::in_order()};
    const int NBUF = 64, ROUNDS = 3;
    const size_t sizes[] = {1, 8, 16, 64, 100, 256, 1000, 2048, 4096, 65536};
    long errors = 0, checked = 0;

    for (size_t size : sizes) {
        std::vector<uint8_t *> bufs(NBUF);
        for (int i = 0; i < NBUF; i++) bufs[i] = sycl::malloc_device<uint8_t>(size, q);
        std::vector<uint8_t> host(size);

        for (int round = 0; round < ROUNDS; round++) {
            if (rank == 0) {
                for (int i = 0; i < NBUF; i++) {
                    for (size_t b = 0; b < size; b++) host[b] = pat(size, i, b, round);
                    q.memcpy(bufs[i], host.data(), size).wait();
                }
                for (int i = 0; i < NBUF; i++)
                    MPI_Send(bufs[i], (int)size, MPI_BYTE, 1, i, MPI_COMM_WORLD);
            } else {
                for (int i = 0; i < NBUF; i++) q.memset(bufs[i], 0xEE, size).wait();
                for (int i = 0; i < NBUF; i++)
                    MPI_Recv(bufs[i], (int)size, MPI_BYTE, 0, i, MPI_COMM_WORLD,
                             MPI_STATUS_IGNORE);
                for (int i = 0; i < NBUF; i++) {
                    q.memcpy(host.data(), bufs[i], size).wait();
                    for (size_t b = 0; b < size; b++) {
                        checked++;
                        if (host[b] != pat(size, i, b, round)) {
                            if (errors < 10)
                                fprintf(stderr, "MISMATCH size %zu buf %d byte %zu round %d: "
                                        "got 0x%02x want 0x%02x (buf %p)\n", size, i, b, round,
                                        host[b], pat(size, i, b, round), (void *)bufs[i]);
                            errors++;
                        }
                    }
                }
            }
            MPI_Barrier(MPI_COMM_WORLD);
        }
        for (int i = 0; i < NBUF; i++) sycl::free(bufs[i], q);
    }

    if (rank == 1)
        printf("pooled_check: %s (%ld bad of %ld bytes)\n", errors ? "FAIL" : "PASS", errors, checked);
    MPI_Bcast(&errors, 1, MPI_LONG, 1, MPI_COMM_WORLD);
    MPI_Finalize();
    return errors ? 1 : 0;
}
