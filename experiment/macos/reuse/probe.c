/* Does the footprint count memory the allocator reuses? probe <size> <keep one in> [<larger by, each round>] 
   Takes 384 MiB, writes it, frees it, then takes blocks again and keeps one in <n>.
   Each block holds a pattern of its own, checked at the end. */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <libproc.h>
#include <sys/resource.h>
#include <malloc/malloc.h>
#include <mach/mach.h>
#define M (1024.0 * 1024.0)
static uint64_t mix(uint64_t x) { x ^= x >> 30; x *= 0xbf58476d1ce4e5b9; x ^= x >> 27; x *= 0x94d049bb133111eb; return x ^ x >> 31; }
static void fill(uint64_t *p, size_t n, uint64_t seed) { for (size_t i = 0; i < n / 8; i++) p[i] = mix(seed * 1000003 + i); }
static int same(uint64_t *p, size_t n, uint64_t seed) { for (size_t i = 0; i < n / 8; i++) if (p[i] != mix(seed * 1000003 + i)) return 0; return 1; }
static double fp(void) { struct rusage_info_v0 u; proc_pid_rusage(getpid(), RUSAGE_INFO_V0, (rusage_info_t *)&u); return u.ri_phys_footprint / M; }
static double used(void) { malloc_statistics_t s; malloc_zone_statistics(NULL, &s); return s.size_in_use / M; }
static task_vm_info_data_t info(void) { task_vm_info_data_t t; mach_msg_type_number_t c = TASK_VM_INFO_COUNT; task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&t, &c); return t; }
static double us(void (*f)(void)) { struct timespec a, b; clock_gettime(CLOCK_MONOTONIC, &a); for (int i = 0; i < 50; i++) f(); clock_gettime(CLOCK_MONOTONIC, &b); return ((b.tv_sec - a.tv_sec) * 1e6 + (b.tv_nsec - a.tv_nsec) / 1e3) / 50; }
static void a(void) { fp(); } static void b(void) { used(); } static void c(void) { info(); }
static int order(const void *a, const void *b) { uintptr_t x = *(uintptr_t *)a, y = *(uintptr_t *)b; return (x > y) - (x < y); }
static double last;
int main(int n, char **v) {
    size_t size = strtoull(v[1], 0, 10), one = strtoull(v[2], 0, 10), grow = n > 3 ? strtoull(v[3], 0, 10) : 0, base = size, bytes = 0, vm = 0, temp = 384u << 20, count = temp / size;
    uint64_t **t = calloc(count, 8), **k = calloc(8 * count, 8), seed = 1; size_t kept = 0; double worst = 0; uint64_t *seeds = calloc(8 * count, 8); size_t *lens = calloc(8 * count, 8);
    for (int round = 0; round < 6; round++) {
        size = base + round * grow; count = temp / size;
        for (size_t i = 0; i < count; i++) { t[i] = malloc(size); fill(t[i], size, seed++); }
        for (size_t i = 0; i < count; i++) free(t[i]);
        /* half of it again, with one in <one> kept, the others freed at the end of the round */
        size_t m = 0;
        for (size_t i = 0; i < count / 2; i++) {
            uint64_t *p = malloc(size); fill(p, size, seed);
            if (i % one == 0) { k[kept] = p; lens[kept] = size; bytes += size; vm += size > 32768 ? (size + 16383) / 16384 * 16384 : (size + 15) / 16 * 16; seeds[kept++] = seed; } else t[m++] = p;
            seed++;
        }
        for (size_t i = 0; i < m; i++) free(t[i]);
        double live = bytes / M, f = fp(), u = used(); task_vm_info_data_t i = info();
        if (live / f > worst) worst = live / f; last = f;
        if (round == 5) printf("size %9zu keep 1 in %zu: live %5.0f footprint %5.0f in-use %5.0f resident %5.0f internal %5.0f reusable %5.0f compressed %4.0f | worst live/footprint %.2f | us: footprint %.2f in-use %.1f task_info %.2f",
            size, one, live, f, u, i.resident_size / M, i.internal / M, i.reusable / M, i.compressed / M, worst, us(a), us(b), us(c));
    }
    /* pages that hold a kept block, which nobody can take back */
    uintptr_t *pages = calloc(2 * kept * (size / 16384 + 2), 8); size_t held = 0;
    for (size_t i = 0; i < kept; i++) for (uintptr_t p = (uintptr_t)k[i] >> 14; p <= ((uintptr_t)k[i] + lens[i] - 1) >> 14; p++) pages[held++] = p;
    qsort(pages, held, 8, order); size_t pinned = 0; for (size_t i = 0; i < held; i++) pinned += !i || pages[i] != pages[i - 1];
    double truth = pinned / 64.0, seen = last > bytes / M ? last : bytes / M, now = last > vm / M ? last : vm / M;
    printf(" | pages kept in use %5.0f, over the larger of live and footprint %.2f, over that of the VM's count (%.0f) and footprint %.2f", truth, truth / seen, vm / M, truth / now);
    int ok = 1; for (size_t i = 0; i < kept; i++) ok &= same(k[i], lens[i], seeds[i]);
    printf(" | read back %s\n", ok ? "right" : "WRONG");
    return !ok;
}
