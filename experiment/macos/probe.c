// What macOS says about memory, and what RLIMIT_AS does there.
#include <libproc.h>
#include <mach/mach.h>
#include <malloc/malloc.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static const double MIB = 1048576.0;

static task_vm_info_data_t own(void) {
  task_vm_info_data_t info;
  memset(&info, 0, sizeof info);
  mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
  return info;
}

static double seconds(void) {
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return now.tv_sec + now.tv_nsec / 1e9;
}

static uint64_t available(int show) {
  vm_statistics64_data_t vm;
  mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
  double start = seconds();
  kern_return_t got = host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &count);
  double took = seconds() - start;
  if (got != KERN_SUCCESS) return 0;
  uint64_t pages = (uint64_t)vm.free_count - vm.speculative_count + vm.external_page_count + vm.purgeable_count;
  if (show) {
    printf("host_statistics64 (%.1f us), MiB: free %.0f (of it speculative %.0f), active %.0f, inactive %.0f, wired %.0f, file-backed %.0f, anonymous %.0f, purgeable %.0f, compressor %.0f\n",
           took * 1e6, vm.free_count * (vm_kernel_page_size / MIB), vm.speculative_count * (vm_kernel_page_size / MIB),
           vm.active_count * (vm_kernel_page_size / MIB), vm.inactive_count * (vm_kernel_page_size / MIB),
           vm.wire_count * (vm_kernel_page_size / MIB), vm.external_page_count * (vm_kernel_page_size / MIB),
           vm.internal_page_count * (vm_kernel_page_size / MIB), vm.purgeable_count * (vm_kernel_page_size / MIB),
           vm.compressor_page_count * (vm_kernel_page_size / MIB));
  }
  return pages * vm_kernel_page_size;
}

static double footprint(void) {
  struct rusage_info_v0 usage;
  if (proc_pid_rusage(getpid(), RUSAGE_INFO_V0, (rusage_info_t *)&usage)) return -1;
  return usage.ri_phys_footprint / MIB;
}

static void read_cost(const char *when) {
  double best = 1e9, sum = 0;
  for (int round = 0; round < 20; round++) {
    double start = seconds();
    for (int i = 0; i < 1000; i++) sum += footprint();
    double took = (seconds() - start) * 1e3;
    if (took < best) best = took;
  }
  double task = 1e9;
  for (int round = 0; round < 20; round++) {
    double start = seconds();
    for (int i = 0; i < 1000; i++) sum += own().phys_footprint;
    double took = (seconds() - start) * 1e3;
    if (took < task) task = took;
  }
  printf("one read of the footprint, %s: proc_pid_rusage %.2f us, task_info %.2f us (%.0f)\n", when, best, task, footprint());
}

// Fills 512 MiB with blocks of one size and frees them: all, or the second half,
// or every other one.
static void falls(size_t block) {
  size_t count = ((size_t)512 << 20) / block;
  fflush(stdout);
  pid_t child = fork();
  if (child) { int status; waitpid(child, &status, 0); if (status) printf("  ended with %d\n", status); return; }
  alarm(120);
  char **blocks = malloc(count * sizeof *blocks);
  memset(blocks, 0, count * sizeof *blocks);
  double empty = footprint(), full;
  printf("  blocks of %8zu:", block);
  for (int way = 0; way < 3; way++) {
    for (size_t i = 0; i < count; i++) if (!blocks[i]) { blocks[i] = malloc(block); memset(blocks[i], 1, block); }
    full = footprint();
    size_t gone = 0;
    for (size_t i = 0; i < count; i++)
      if (way == 2 || (way == 0 ? i >= count / 2 : i % 2)) { free(blocks[i]); blocks[i] = NULL; gone += block; }
    double now = footprint();
    usleep(300000);
    double later = footprint(), began = seconds();
    malloc_zone_pressure_relief(NULL, 0);
    printf(" %s %.0f -> %.0f, after 0.3 s %.0f, given back %.0f (%.1f ms);", way == 0 ? "second half" : way == 1 ? "every other" : "all", full - empty, now - empty, later - empty, footprint() - empty, (seconds() - began) * 1e3);
  }
  puts("");
  fflush(stdout);
  _exit(0);
}

// Whether the kernel takes freed blocks back when others need the memory.
static void under_pressure(size_t block) {
  fflush(stdout);
  int ready[2]; if (pipe(ready)) return;
  pid_t child = fork();
  if (!child) {
    alarm(60);
    size_t count = ((size_t)1536 << 20) / block;
    char **blocks = malloc(count * sizeof *blocks);
    for (size_t i = 0; i < count; i++) { blocks[i] = malloc(block); memset(blocks[i], 1, block); }
    double full = footprint();
    for (size_t i = 0; i < count; i++) free(blocks[i]);
    printf("  1536 MiB in blocks of %zu: %.0f MiB, freed %.0f, then each second:", block, full, footprint());
    fflush(stdout);
    write(ready[1], "x", 1);
    for (int i = 0; i < 10; i++) { sleep(1); printf(" %.0f", footprint()); fflush(stdout); }
    puts(""); fflush(stdout); _exit(0);
  }
  char byte; read(ready[0], &byte, 1);
  uint64_t size = available(0) + ((uint64_t)700 << 20);
  char *taken = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
  uint64_t word = 88172645463325252ull;
  for (uint64_t at = 0; at + 8 <= size; at += 8) { word ^= word << 13; word ^= word >> 7; word ^= word << 17; *(uint64_t *)(taken + at) = word; }
  double left = available(0) / MIB;
  int status; waitpid(child, &status, 0);
  printf("    while another program took %.0f MiB of random bytes, after which %.0f MiB were available\n", size / MIB, left);
  munmap(taken, size);
}

static void number(const char *name) {
  uint64_t value = 0;
  size_t size = sizeof value;
  if (sysctlbyname(name, &value, &size, NULL, 0)) printf("%s: not there\n", name);
  else printf("%s = %llu\n", name, value);
}

// The lowest soft limit that is accepted, to a MiB. The old one is set again.
static rlim_t lowest(int which) {
  struct rlimit had, try;
  getrlimit(which, &had);
  rlim_t low = 0, high = (rlim_t)1 << 47;
  while (high - low > 1 << 20) {
    rlim_t middle = low + (high - low) / 2;
    try = had;
    try.rlim_cur = middle;
    if (setrlimit(which, &try) == 0) high = middle; else low = middle;
  }
  if (setrlimit(which, &had)) perror("the old limit again");
  return high;
}

static void after_limit(const char *name, size_t block, int touch) {
  // How much blocks of one size can be had in a limit of what is there and 1 GiB.
  fflush(stdout);
  pid_t child = fork();
  if (child) { int status; waitpid(child, &status, 0); if (status) printf("  ended with %d\n", status); return; }
  alarm(60);
  struct rlimit limit;
  getrlimit(RLIMIT_AS, &limit);
  limit.rlim_cur = lowest(RLIMIT_AS) + ((rlim_t)1 << 30);
  if (setrlimit(RLIMIT_AS, &limit)) { perror("setrlimit"); _exit(1); }
  uint64_t had = 0;
  double start = seconds();
  while (had < (uint64_t)3 << 30) {
    char *got = malloc(block);
    if (!got) break;
    if (touch) memset(got, 1, block);
    had += block;
  }
  printf("  %s: %.0f MiB of blocks of %zu until malloc failed (or 3072 at most), footprint %.0f MiB, %.1f s\n",
         name, had / MIB, block, own().phys_footprint / MIB, seconds() - start);
  fflush(stdout);
  _exit(0);
}

int main(void) {
  if (getenv("ONLY_AVAILABLE")) { printf("%llu\n", available(0)); return 0; }
  if (getenv("ONLY_FALLS")) {
    size_t sizes[] = {48, 600, 5000, 40000, 1 << 20, 64 << 20};
    for (unsigned i = 0; i < sizeof sizes / sizeof *sizes; i++) falls(sizes[i]);
    return 0;
  }
  task_vm_info_data_t info = own();
  printf("own: virtual size %.0f MiB, footprint %.1f MiB, resident %.1f MiB\n",
         info.virtual_size / MIB, info.phys_footprint / MIB, info.resident_size / MIB);
  number("hw.memsize"); number("hw.pagesize"); number("kern.memorystatus_level");
  number("vm.page_free_count"); number("vm.page_speculative_count"); number("vm.page_pageable_external_count"); number("vm.page_purgeable_count");
  printf("available as in the design: %.0f MiB\n", available(1) / MIB);
  struct rlimit stack; getrlimit(RLIMIT_STACK, &stack); printf("native stack %llu KiB\n", stack.rlim_cur / 1024);

  vm_address_t *zones; unsigned count;
  if (malloc_get_all_zones(mach_task_self(), NULL, &zones, &count) == KERN_SUCCESS)
    for (unsigned i = 0; i < count; i++) printf("malloc zone %s\n", malloc_get_zone_name((malloc_zone_t *)zones[i]));

  printf("size asked: malloc_good_size, malloc_size\n");
  size_t sizes[] = {1, 16, 17, 24, 32, 40, 48, 56, 64, 100, 200, 256, 257, 300, 512, 600, 1000, 1008, 1009, 1100, 2000, 3000, 5000, 9000, 15000, 24000, 32768, 32769, 40000, 70000, 131072, 200000, 1000000, 5000000, 9000000, 20000000};
  for (unsigned i = 0; i < sizeof sizes / sizeof *sizes; i++) {
    void *got = malloc(sizes[i]);
    printf(" %zu: %zu, %zu;", sizes[i], malloc_good_size(sizes[i]), malloc_size(got));
    free(got);
  }
  puts("");
  double start = seconds(); size_t sum = 0;
  for (size_t i = 0; i < 10000000; i++) sum += malloc_good_size((i & 1023) + 1);
  printf("malloc_good_size: %.1f ns a call (%zu)\n", (seconds() - start) * 100, sum);

  printf("lowest RLIMIT_AS accepted %.0f MiB, lowest RLIMIT_DATA %.0f MiB\n", lowest(RLIMIT_AS) / MIB, lowest(RLIMIT_DATA) / MIB);
  puts("with RLIMIT_AS at the lowest and 1 GiB:");
  after_limit("tiny", 48, 1); after_limit("small", 600, 1); after_limit("medium", 40000, 1); after_limit("16 MiB", 16 << 20, 1); after_limit("256 MiB, untouched", 256 << 20, 0);

  read_cost("small process");
  { char **held = malloc(10000000 * sizeof *held); for (int i = 0; i < 10000000; i++) { held[i] = malloc(64); held[i][0] = 1; }
    read_cost("10 million blocks held");
    for (int i = 0; i < 10000000; i++) free(held[i]);
    free(held); }
  puts("512 MiB in blocks, MiB of footprint before and after they are freed:");
  size_t held_sizes[] = {48, 600, 5000, 40000, 1 << 20, 64 << 20};
  for (unsigned i = 0; i < sizeof held_sizes / sizeof *held_sizes; i++) falls(held_sizes[i]);
  puts("freed memory under pressure:");
  under_pressure(48); under_pressure(40000); under_pressure(1 << 20); under_pressure(64 << 20);
  puts("a block that doubles by realloc, filled each time:");
  size_t size = 1 << 20; char *block = malloc(size); memset(block, 1, size);
  while (size < (size_t)1 << 30) {
    task_vm_info_data_t before = own();
    double began = seconds();
    char *moved = realloc(block, size * 2);
    double took = seconds() - began;
    task_vm_info_data_t after = own();
    printf("  to %5.0f MiB: %7.3f ms, %s, footprint %.0f before, %.0f after, peak so far %.0f\n", size * 2 / MIB, took * 1e3,
           moved == block ? "in place" : "moved", before.phys_footprint / MIB, after.phys_footprint / MIB,
           after.ledger_phys_footprint_peak / MIB);
    block = moved; memset(block + size, 1, size); size *= 2;
  }
  free(block);
  return 0;
}
