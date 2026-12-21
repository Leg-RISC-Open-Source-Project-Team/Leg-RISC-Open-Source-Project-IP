// SPDX-License-Identifier: Apache-2.0
#pragma once
#include <stddef.h>
#define HAS_FLOAT 0
#define HAS_TIME_H 0
#define HAS_PRINTF 0
#define HAS_STDIO 0
#define USE_CLOCK 0
#define MEM_METHOD MEM_STATIC
#define SEED_METHOD SEED_VOLATILE
#define MULTITHREAD 1
#define MAIN_HAS_NOARGC 1
#define MAIN_HAS_NORETURN 0
#define COMPILER_VERSION __VERSION__
#ifdef __riscv
#define COMPILER_FLAGS "-O2 -mabi=ilp32"
#else
#define COMPILER_FLAGS "-O2 -marm"
#endif
#define MEM_LOCATION "RTL RAM"
#define align_mem(x) ((void *)(((ee_ptr_int)(x)+3u)&~3u))
typedef unsigned char ee_u8;
typedef short ee_s16;
typedef unsigned short ee_u16;
typedef int ee_s32;
typedef unsigned ee_u32, ee_ptr_int, CORE_TICKS;
typedef size_t ee_size_t;
typedef float ee_f32;
typedef struct { ee_u8 portable_id; } core_portable;
extern ee_u32 default_num_contexts;
void portable_init(core_portable *, int *, char **);
void portable_fini(core_portable *);
int ee_printf(const char *, ...);
