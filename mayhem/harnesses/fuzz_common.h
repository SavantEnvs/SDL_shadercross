/* Shared helpers for the SDL_shadercross fuzz harnesses (mayhem/ layer, not upstream code). */
#ifndef FUZZ_COMMON_H
#define FUZZ_COMMON_H
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <SDL3/SDL.h>
#include <SDL3_shadercross/SDL_shadercross.h>

/* The library hands the bytecode to SPIRV-Cross as a uint32_t word array, so callers own a
 * 4-byte-aligned buffer. Copy the fuzzer's bytes into one (malloc is suitably aligned), so a
 * misaligned pointer from the harness itself can never be what UBSan reports. */
static uint8_t *fuzz_aligned_copy(const uint8_t *data, size_t size)
{
    uint8_t *buf = (uint8_t *)malloc(size ? size : 1);
    if (buf && size) {
        memcpy(buf, data, size);
    }
    return buf;
}

int LLVMFuzzerInitialize(int *argc, char ***argv)
{
    (void)argc;
    (void)argv;
    /* Loads the optional vkd3d D3DCompile; absent in the image, which the library accepts. */
    SDL_ShaderCross_Init();
    return 0;
}
#endif
