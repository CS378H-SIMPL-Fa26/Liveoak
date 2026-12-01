#define _POSIX_C_SOURCE 200809L
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

extern int lo_bench_entry(void);

static int64_t now_ns(void)
{
    struct timespec time;
    if (clock_gettime(CLOCK_MONOTONIC, &time) != 0)
        exit(EXIT_FAILURE);
    return (int64_t)time.tv_sec * 1000000000 + time.tv_nsec;
}

int main(int argc, char **argv)
{
    if (argc != 3)
        return EXIT_FAILURE;
    int warmups = atoi(argv[1]);
    int samples = atoi(argv[2]);
    for (int i = 0; i < warmups; i++)
        lo_bench_entry();
    for (int i = 0; i < samples; i++) {
        int64_t start = now_ns();
        int checksum = lo_bench_entry();
        int64_t ns = now_ns() - start;
        printf("{\"ns\":%" PRId64 ",\"checksum\":%d}\n", ns, checksum);
    }
}
