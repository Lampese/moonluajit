// Minimal executable memory management for MoonLuaJIT.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <sys/mman.h>
#include <unistd.h>
#ifdef __APPLE__
#include <pthread.h>
#include <libkern/OSCacheControl.h>
#endif
#endif

typedef struct {
  void *code;
  size_t size;
} code_block_t;

#define MAX_CODE_BLOCKS 256
static code_block_t code_blocks[MAX_CODE_BLOCKS];
static int num_code_blocks = 0;

static size_t get_page_size(void) {
#ifdef _WIN32
  SYSTEM_INFO si;
  GetSystemInfo(&si);
  return (size_t)si.dwPageSize;
#else
  return (size_t)sysconf(_SC_PAGESIZE);
#endif
}

static size_t round_up_to_page(size_t size) {
  size_t page_size = get_page_size();
  return (size + page_size - 1) & ~(page_size - 1);
}

int64_t moonluajit_alloc_exec(int size) {
  if (size <= 0 || num_code_blocks >= MAX_CODE_BLOCKS) {
    return 0;
  }

  size_t alloc_size = round_up_to_page((size_t)size);

#ifdef _WIN32
  void *ptr = VirtualAlloc(NULL, alloc_size, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
#else
#ifdef __APPLE__
  int flags = MAP_PRIVATE | MAP_ANONYMOUS;
#ifdef MAP_JIT
  flags |= MAP_JIT;
#endif
  void *ptr = mmap(NULL, alloc_size, PROT_READ | PROT_WRITE | PROT_EXEC, flags, -1, 0);
#else
  void *ptr = mmap(NULL, alloc_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
#endif
  if (ptr == MAP_FAILED) {
    return 0;
  }
#endif

  code_blocks[num_code_blocks].code = ptr;
  code_blocks[num_code_blocks].size = alloc_size;
  num_code_blocks++;
  return (int64_t)ptr;
}

int moonluajit_copy_code(int64_t dest, const uint8_t *src, int size) {
  void *ptr = (void *)dest;
  if (!ptr || !src || size <= 0) {
    return -1;
  }

  size_t alloc_size = 0;
  void *block_base = NULL;
  for (int i = 0; i < num_code_blocks; i++) {
    uint8_t *base = (uint8_t *)code_blocks[i].code;
    uint8_t *end = base + code_blocks[i].size;
    if ((uint8_t *)ptr >= base && (uint8_t *)ptr < end) {
      alloc_size = code_blocks[i].size;
      block_base = base;
      break;
    }
  }
  if (alloc_size == 0) {
    return -1;
  }

#ifndef _WIN32
#ifdef __APPLE__
#ifdef MAP_JIT
  pthread_jit_write_protect_np(0);
#endif
#else
  if (mprotect(block_base, alloc_size, PROT_READ | PROT_WRITE) != 0) {
    return -1;
  }
#endif
#endif

  memcpy(ptr, src, (size_t)size);

#ifndef _WIN32
#ifdef __APPLE__
#ifdef MAP_JIT
  pthread_jit_write_protect_np(1);
#endif
#else
  if (mprotect(block_base, alloc_size, PROT_READ | PROT_EXEC) != 0) {
    return -1;
  }
#endif
#endif

#if defined(__aarch64__) && !defined(_WIN32)
  __builtin___clear_cache((char *)ptr, (char *)ptr + size);
#elif defined(__APPLE__)
  sys_icache_invalidate(ptr, (size_t)size);
#endif

  return 0;
}

int moonluajit_free_exec(int64_t ptr_i64) {
  void *ptr = (void *)ptr_i64;
  if (!ptr) {
    return -1;
  }

  for (int i = 0; i < num_code_blocks; i++) {
    if (code_blocks[i].code == ptr) {
#ifdef _WIN32
      VirtualFree(ptr, 0, MEM_RELEASE);
#else
      munmap(ptr, code_blocks[i].size);
#endif
      for (int j = i; j < num_code_blocks - 1; j++) {
        code_blocks[j] = code_blocks[j + 1];
      }
      num_code_blocks--;
      return 0;
    }
  }
  return -1;
}
