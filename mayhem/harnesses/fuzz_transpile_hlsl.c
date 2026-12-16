/* SPIR-V -> HLSL through the public API SDL_ShaderCross_TranspileHLSLFromSPIRV.
 * Input: byte 0 = control (bits 0-1 shader stage, bit 2 PSSL compatibility, bit 3 cull unused
 * bindings), the rest = SPIR-V bytecode. */
#include "fuzz_common.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    if (size < 1) {
        return -1;
    }
    const uint8_t ctl = data[0];
    uint8_t *code = fuzz_aligned_copy(data + 1, size - 1);
    if (!code) {
        return 0;
    }

    SDL_PropertiesID props = 0;
    if (ctl & 0x0c) {
        props = SDL_CreateProperties();
        if (ctl & 0x04) {
            SDL_SetBooleanProperty(props, SDL_SHADERCROSS_PROP_SPIRV_PSSL_COMPATIBILITY_BOOLEAN, true);
        }
        if (ctl & 0x08) {
            SDL_SetBooleanProperty(props, SDL_SHADERCROSS_PROP_SHADER_CULL_UNUSED_BINDINGS_BOOLEAN, true);
        }
    }

    SDL_ShaderCross_SPIRV_Info info;
    SDL_zero(info);
    info.bytecode = code;
    info.bytecode_size = size - 1;
    info.entrypoint = "main";
    info.shader_stage = (SDL_ShaderCross_ShaderStage)((ctl & 3) % 3);
    info.props = props;

    void *hlsl = SDL_ShaderCross_TranspileHLSLFromSPIRV(&info);
    SDL_free(hlsl);

    if (props) {
        SDL_DestroyProperties(props);
    }
    free(code);
    return 0;
}
