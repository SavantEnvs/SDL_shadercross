/* SPIR-V -> MSL through the public API SDL_ShaderCross_TranspileMSLFromSPIRV.
 * Input: byte 0 = control (bits 0-1 shader stage, bits 2-3 MSL version: library default
 * 1.2.0 / 2.0.0 / 2.3.0 / 3.0.0, bit 4 cull unused bindings), the rest = SPIR-V bytecode. */
#include "fuzz_common.h"

static const char *const msl_versions[4] = { NULL, "2.0.0", "2.3.0", "3.0.0" };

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
    const char *ver = msl_versions[(ctl >> 2) & 3];
    if (ver || (ctl & 0x10)) {
        props = SDL_CreateProperties();
        if (ver) {
            SDL_SetStringProperty(props, SDL_SHADERCROSS_PROP_SPIRV_MSL_VERSION_STRING, ver);
        }
        if (ctl & 0x10) {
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

    void *msl = SDL_ShaderCross_TranspileMSLFromSPIRV(&info);
    SDL_free(msl);

    if (props) {
        SDL_DestroyProperties(props);
    }
    free(code);
    return 0;
}
