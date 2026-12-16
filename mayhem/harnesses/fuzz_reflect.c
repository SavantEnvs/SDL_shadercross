/* SPIR-V reflection through the public APIs SDL_ShaderCross_ReflectGraphicsSPIRV and
 * SDL_ShaderCross_ReflectComputeSPIRV. Input: the raw SPIR-V bytecode (both are run on it). */
#include "fuzz_common.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    uint8_t *code = fuzz_aligned_copy(data, size);
    if (!code) {
        return 0;
    }

    volatile size_t sink = 0;
    SDL_ShaderCross_GraphicsShaderMetadata *g = SDL_ShaderCross_ReflectGraphicsSPIRV(code, size, 0);
    if (g) {
        /* Walk what the library returned, as a caller (the shadercross CLI) does. */
        for (Uint32 i = 0; i < g->num_inputs; i++) {
            sink += SDL_strlen(g->inputs[i].name) + g->inputs[i].location + g->inputs[i].vector_size;
        }
        for (Uint32 i = 0; i < g->num_outputs; i++) {
            sink += SDL_strlen(g->outputs[i].name) + g->outputs[i].location + g->outputs[i].vector_size;
        }
        SDL_free(g);
    }

    SDL_ShaderCross_ComputePipelineMetadata *c = SDL_ShaderCross_ReflectComputeSPIRV(code, size, 0);
    if (c) {
        sink += c->threadcount_x + c->num_readwrite_storage_buffers;
        SDL_free(c);
    }
    (void)sink;
    free(code);
    return 0;
}
