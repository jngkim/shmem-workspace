/* Diagnostic tool to check if CXI can map GPU memory */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <rdma/fabric.h>
#include <rdma/fi_domain.h>
#include <rdma/fi_errno.h>
#include <level_zero/ze_api.h>
#include <unistd.h>
#include <time.h>

#define CHECK_ZE(call) do { \
    ze_result_t status = (call); \
    if (status != ZE_RESULT_SUCCESS) { \
        fprintf(stderr, "ZE error at %s:%d: %d\n", __FILE__, __LINE__, status); \
        return 1; \
    } \
} while(0)

int test_mapping(ze_context_handle_t context, ze_device_handle_t device,
                 struct fid_domain *domain, size_t buffer_size, int test_num) {
    void *gpu_buffer;
    struct fid_mr *mr;
    int ret;

    /* Allocate device memory */
    ze_device_mem_alloc_desc_t allocDesc = {
        ZE_STRUCTURE_TYPE_DEVICE_MEM_ALLOC_DESC, NULL, 0, 0
    };

    ze_result_t ze_ret = zeMemAllocDevice(context, &allocDesc, buffer_size, 64, device, &gpu_buffer);
    if (ze_ret != ZE_RESULT_SUCCESS) {
        printf("  [FAIL] Test %d: GPU allocation failed (error %d)\n", test_num, ze_ret);
        return 1;
    }

    /* Try to register with CXI */
    struct iovec iov = { .iov_base = gpu_buffer, .iov_len = buffer_size };
    struct fi_mr_attr mr_attr = {
        .mr_iov = &iov,
        .iov_count = 1,
        .access = FI_REMOTE_READ | FI_REMOTE_WRITE | FI_READ | FI_WRITE,
        .requested_key = 0,
        .context = NULL,
        .iface = FI_HMEM_ZE,
        .device.ze = 0,
        .offset = 0
    };

    ret = fi_mr_regattr(domain, &mr_attr, 0, &mr);

    if (ret) {
        printf("  [FAIL] Test %d: fi_mr_regattr failed: %s (%d) [GPU addr=%p, size=%zu]\n",
               test_num, fi_strerror(-ret), ret, gpu_buffer, buffer_size);
        zeMemFree(context, gpu_buffer);
        return 1;
    }

    printf("  [PASS] Test %d: Successfully mapped GPU memory [addr=%p, size=%zu]\n",
           test_num, gpu_buffer, buffer_size);

    /* Cleanup */
    fi_close(&mr->fid);
    zeMemFree(context, gpu_buffer);
    return 0;
}

int main(int argc, char **argv) {
    struct fi_info *info;
    struct fid_fabric *fabric;
    struct fid_domain *domain;
    ze_driver_handle_t driver;
    ze_device_handle_t device;
    ze_context_handle_t context;
    int num_tests = 10;
    int failures = 0;
    size_t buffer_size = 512 * 1024 * 1024; // 512MB
    int delay_ms = 100;

    if (argc > 1) num_tests = atoi(argv[1]);
    if (argc > 2) buffer_size = atoll(argv[2]) * 1024 * 1024; // MB
    if (argc > 3) delay_ms = atoi(argv[3]);

    printf("=== CXI GPU Memory Mapping Health Check ===\n");
    printf("Tests: %d, Buffer Size: %zu MB, Delay: %d ms\n\n",
           num_tests, buffer_size / (1024*1024), delay_ms);

    /* Initialize Level Zero */
    CHECK_ZE(zeInit(0));

    uint32_t driverCount = 1;
    CHECK_ZE(zeDriverGet(&driverCount, &driver));

    uint32_t deviceCount = 1;
    CHECK_ZE(zeDeviceGet(driver, &deviceCount, &device));

    ze_context_desc_t contextDesc = {ZE_STRUCTURE_TYPE_CONTEXT_DESC, NULL, 0};
    CHECK_ZE(zeContextCreate(driver, &contextDesc, &context));

    /* Initialize libfabric CXI */
    setenv("FI_PROVIDER", "cxi", 1);

    if (fi_getinfo(FI_VERSION(1, 14), NULL, NULL, 0, NULL, &info)) {
        fprintf(stderr, "fi_getinfo failed\n");
        return 1;
    }

    if (fi_fabric(info->fabric_attr, &fabric, NULL)) {
        fprintf(stderr, "fi_fabric failed\n");
        return 1;
    }

    if (fi_domain(fabric, info, &domain, NULL)) {
        fprintf(stderr, "fi_domain failed\n");
        return 1;
    }

    /* Run tests */
    for (int i = 1; i <= num_tests; i++) {
        failures += test_mapping(context, device, domain, buffer_size, i);

        if (i < num_tests && delay_ms > 0) {
            usleep(delay_ms * 1000);
        }
    }

    /* Cleanup */
    fi_close(&domain->fid);
    fi_close(&fabric->fid);
    fi_freeinfo(info);
    zeContextDestroy(context);

    /* Summary */
    printf("\n=== Summary ===\n");
    printf("Total tests: %d\n", num_tests);
    printf("Passed: %d\n", num_tests - failures);
    printf("Failed: %d\n", failures);

    if (failures == 0) {
        printf("Status: HEALTHY - CXI can map GPU memory\n");
        return 0;
    } else if (failures == num_tests) {
        printf("Status: BROKEN - CXI cannot map GPU memory\n");
        return 2;
    } else {
        printf("Status: INTERMITTENT - CXI has issues mapping GPU memory\n");
        return 1;
    }
}
