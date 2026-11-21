#ifndef LO_DEBUG_INFO_H
#define LO_DEBUG_INFO_H
#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>

typedef struct { const char *file; int line; } Source;
void info_load(pid_t pid);
void info_clear(void);
bool info_address(const char *spec, uint64_t *address);
bool info_source(uint64_t address, Source *source);
void info_describe(uint64_t address);
bool info_function_start(uint64_t address);
#endif
