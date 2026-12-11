// Microbenchmark of a small Level Zero device<->host copy done the ways ze_copy could do it.
// Modes: regular cmdlist (append/close/execute/sync/reset, as uct_ze_copy_ep_zcopy),
//        immediate cmdlist synchronous, immediate cmdlist async + host-visible event,
//        immediate cmdlist + zeCommandListHostSynchronize.
// Host memory: malloc (pageable), zeMemAllocHost, malloc + zexDriverImportExternalPointer.
// Engines: copy (first copy-only ordinal) and compute.
// Usage: zecopy_bench [size=64] [iters=2000]  (ZE_AFFINITY_MASK picks the GPU)
#include <level_zero/ze_api.h>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#define CHK(x) do { ze_result_t r_ = (x); if (r_ != ZE_RESULT_SUCCESS) { \
    fprintf(stderr, "%s:%d %s = 0x%x\n", __FILE__, __LINE__, #x, r_); exit(1); } } while (0)

using clk = std::chrono::steady_clock;
static ze_context_handle_t ctx;
static ze_device_handle_t dev;
static ze_driver_handle_t drv;

static uint32_t ordinal_of(bool copy_only)
{
    uint32_t n = 0;
    zeDeviceGetCommandQueueGroupProperties(dev, &n, nullptr);
    std::vector<ze_command_queue_group_properties_t> p(n);
    for (auto &x : p) x = {ZE_STRUCTURE_TYPE_COMMAND_QUEUE_GROUP_PROPERTIES};
    zeDeviceGetCommandQueueGroupProperties(dev, &n, p.data());
    for (uint32_t i = 0; i < n; i++) {
        bool comp = p[i].flags & ZE_COMMAND_QUEUE_GROUP_PROPERTY_FLAG_COMPUTE;
        bool copy = p[i].flags & ZE_COMMAND_QUEUE_GROUP_PROPERTY_FLAG_COPY;
        if (copy_only ? (copy && !comp) : comp) return i;
    }
    return UINT32_MAX;
}

// Returns mean us per round trip pair (D2H + H2D), each a separate blocking copy.
static double run(const char *mode, uint32_t ord, void *d, void *h, size_t size, int iters)
{
    ze_command_queue_desc_t qd = {ZE_STRUCTURE_TYPE_COMMAND_QUEUE_DESC};
    qd.ordinal = ord;
    ze_command_list_desc_t ld = {ZE_STRUCTURE_TYPE_COMMAND_LIST_DESC};
    ld.commandQueueGroupOrdinal = ord;
    ze_command_queue_handle_t q = nullptr;
    ze_command_list_handle_t l = nullptr;
    ze_event_pool_handle_t ep = nullptr;
    ze_event_handle_t ev = nullptr;
    int kind = !strcmp(mode, "regular") ? 0 : !strcmp(mode, "imm-sync") ? 1 :
               !strcmp(mode, "imm-event") ? 2 : 3;

    if (kind == 0) {
        CHK(zeCommandQueueCreate(ctx, dev, &qd, &q));
        CHK(zeCommandListCreate(ctx, dev, &ld, &l));
    } else {
        qd.mode = (kind == 1) ? ZE_COMMAND_QUEUE_MODE_SYNCHRONOUS : ZE_COMMAND_QUEUE_MODE_ASYNCHRONOUS;
        CHK(zeCommandListCreateImmediate(ctx, dev, &qd, &l));
        if (kind == 2) {
            ze_event_pool_desc_t pd = {ZE_STRUCTURE_TYPE_EVENT_POOL_DESC, nullptr,
                                       ZE_EVENT_POOL_FLAG_HOST_VISIBLE, 1};
            CHK(zeEventPoolCreate(ctx, &pd, 1, &dev, &ep));
            ze_event_desc_t ed = {ZE_STRUCTURE_TYPE_EVENT_DESC, nullptr, 0,
                                  ZE_EVENT_SCOPE_FLAG_HOST, ZE_EVENT_SCOPE_FLAG_HOST};
            CHK(zeEventCreate(ep, &ed, &ev));
        }
    }

    auto copy = [&](void *dst, const void *src) {
        if (kind == 0) {
            CHK(zeCommandListAppendMemoryCopy(l, dst, src, size, nullptr, 0, nullptr));
            CHK(zeCommandListClose(l));
            CHK(zeCommandQueueExecuteCommandLists(q, 1, &l, nullptr));
            CHK(zeCommandQueueSynchronize(q, UINT64_MAX));
            CHK(zeCommandListReset(l));
        } else if (kind == 1) {
            CHK(zeCommandListAppendMemoryCopy(l, dst, src, size, nullptr, 0, nullptr));
        } else if (kind == 2) {
            CHK(zeCommandListAppendMemoryCopy(l, dst, src, size, ev, 0, nullptr));
            CHK(zeEventHostSynchronize(ev, UINT64_MAX));
            CHK(zeEventHostReset(ev));
        } else {
            CHK(zeCommandListAppendMemoryCopy(l, dst, src, size, nullptr, 0, nullptr));
            CHK(zeCommandListHostSynchronize(l, UINT64_MAX));
        }
    };

    for (int i = 0; i < 50; i++) { copy(h, d); copy(d, h); }   // warm-up
    auto t0 = clk::now();
    for (int i = 0; i < iters; i++) { copy(h, d); copy(d, h); }
    double us = std::chrono::duration<double, std::micro>(clk::now() - t0).count() / iters / 2;

    if (ev) zeEventDestroy(ev);
    if (ep) zeEventPoolDestroy(ep);
    zeCommandListDestroy(l);
    if (q) zeCommandQueueDestroy(q);
    return us;
}

int main(int argc, char **argv)
{
    size_t size = argc > 1 ? strtoul(argv[1], nullptr, 0) : 64;
    int iters = argc > 2 ? atoi(argv[2]) : 2000;
    CHK(zeInit(ZE_INIT_FLAG_GPU_ONLY));
    uint32_t n = 1;
    CHK(zeDriverGet(&n, &drv));
    n = 1;
    CHK(zeDeviceGet(drv, &n, &dev));
    ze_context_desc_t cd = {ZE_STRUCTURE_TYPE_CONTEXT_DESC};
    CHK(zeContextCreate(drv, &cd, &ctx));

    void *d;
    ze_device_mem_alloc_desc_t dd = {ZE_STRUCTURE_TYPE_DEVICE_MEM_ALLOC_DESC};
    CHK(zeMemAllocDevice(ctx, &dd, size, 64, dev, &d));
    void *usm_host;
    ze_host_mem_alloc_desc_t hd = {ZE_STRUCTURE_TYPE_HOST_MEM_ALLOC_DESC};
    CHK(zeMemAllocHost(ctx, &hd, size, 64, &usm_host));
    void *pageable = aligned_alloc(4096, size < 4096 ? 4096 : size);
    void *imported = aligned_alloc(4096, size < 4096 ? 4096 : size);
    typedef ze_result_t (*import_t)(ze_driver_handle_t, void *, size_t);
    import_t imp = nullptr;
    zeDriverGetExtensionFunctionAddress(drv, "zexDriverImportExternalPointer", (void **)&imp);
    bool have_import = imp && imp(drv, imported, size < 4096 ? 4096 : size) == ZE_RESULT_SUCCESS;

    struct { const char *name; void *h; } hosts[] = {
        {"malloc", pageable}, {"zeMemAllocHost", usm_host}, {"malloc+import", have_import ? imported : nullptr}};
    struct { const char *name; uint32_t ord; } engines[] = {
        {"copy", ordinal_of(true)}, {"compute", ordinal_of(false)}};
    const char *modes[] = {"regular", "imm-sync", "imm-event", "imm-hostsync"};

    printf("size %zu B, iters %d, one blocking copy each way; us per copy\n", size, iters);
    printf("%-8s %-15s %10s %10s %10s %13s\n", "engine", "host", "regular", "imm-sync", "imm-event", "imm-hostsync");
    for (auto &e : engines) {
        if (e.ord == UINT32_MAX) continue;
        for (auto &hm : hosts) {
            if (!hm.h) { printf("%-8s %-15s (import unavailable)\n", e.name, hm.name); continue; }
            printf("%-8s %-15s", e.name, hm.name);
            for (auto m : modes) printf(" %10.2f", run(m, e.ord, d, hm.h, size, iters));
            printf("\n");
        }
    }
    return 0;
}
