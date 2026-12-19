#ifndef MODELBAR_NATIVE_H
#define MODELBAR_NATIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

typedef struct {
    uint64_t total;
    uint64_t wired;
    uint64_t compressed;
    uint64_t cached;
    uint64_t used;
    uint64_t swap;
    bool has_vm;
    bool has_swap;
    int pressure;
    uint32_t cpu[4];
    bool has_cpu;
} MBSystem;

typedef struct {
    int32_t pid;
    int32_t parent;
    uint32_t uid;
    uint64_t start_sec;
    uint64_t start_usec;
    uint64_t footprint;
    uint64_t resident;
    uint64_t cpu_nanoseconds;
    bool has_usage;
    bool has_resident;
    char name[64];
} MBProcess;

MBSystem mb_system(void);
int mb_list_pids(int32_t *out, size_t capacity);
bool mb_process(int32_t pid, MBProcess *out);
int mb_path(int32_t pid, char *out, size_t capacity);
int mb_working_directory(int32_t pid, char *out, size_t capacity);
int mb_arguments(int32_t pid, char *out, size_t capacity);
int mb_local_listeners(int32_t pid, uint16_t *out, size_t capacity);
int mb_terminate(int32_t pid, uint64_t seconds, uint64_t microseconds);
int mb_pressure_level(void);

#endif
