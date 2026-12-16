#!/usr/bin/env bash
#
# mayhem/build.sh — build this repo's fuzz harness(es). EDIT per repo.
#
# Runs inside the commit image (mayhem/Dockerfile) as `mayhem` in /mayhem. The base image
# (ghcr.io/savantenvs/base) already exports the build contract — use these, don't redefine:
#   CC, CXX             stock clang / clang++
#   LIB_FUZZING_ENGINE  -fsanitize=fuzzer   (link into each harness that has a LLVMFuzzer entry)
#   SANITIZER_FLAGS     -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer
#                       (ASan + UBSan, both set to HALT — so Mayhem catches memory AND UB defects)
#   DEBUG_FLAGS         -g -gdwarf-3   (DWARF debug info — always on for fuzz/standalone builds,
#                       independent of the sanitizer off-switch; DWARF version must be < 4)
#   RUST_DEBUG_FLAGS    -C debuginfo=2 -C force-frame-pointers=yes -C llvm-args=-gdwarf-3
#                       (thread through RUSTFLAGS on every cargo-fuzz build)
#   GO_DEBUG_FLAGS      -gcflags=all=-N -l
#                       (thread through go build / go-fuzz-build so the linked ELF keeps symbols)
#   SRC                 /mayhem (the repo source)
#
# Contract: build EVERYTHING here — one runnable binary per fuzz harness, AND the project's test
# suite (so mayhem/test.sh only has to RUN it, never compile). Keep it ADDITIVE (build upstream as
# upstream documents; don't edit upstream files). IMPORTANT: build the PROJECT ITSELF with
# $SANITIZER_FLAGS and $DEBUG_FLAGS (not just the harness) so the fuzzed code is instrumented
# AND carries DWARF < 4 symbols — otherwise ASan/UBSan only see the harness, not the library
# you're trying to find bugs in, and backtraces won't resolve project source lines. Build the TEST
# suite with the project's NORMAL flags (a clean, independent build) so test.sh stays an honest
# functional oracle and won't false-fail on benign UB. Leave the test binary/runner where test.sh
# expects it.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' (empty) — it must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

# Build knobs come from the ENVIRONMENT (overridable), with sane defaults — no if-statements,
# just parameter-expansion fallbacks. Default sanitizers are the base's ASan+UBSan (halting); override
# per build via the Dockerfile's `--build-arg SANITIZER_FLAGS="..."`.
# NB: SANITIZER_FLAGS uses `=` (no colon) on purpose — `=` only fills when the var is UNSET, so an
# explicit EMPTY value (`--build-arg SANITIZER_FLAGS=`) is honored and builds with NO sanitizers
# (useful when you want the program's natural crash / full backtrace, not an ASan report). The other
# knobs use `:=` (default on empty too). MAYHEM_JOBS sets build parallelism (falls back to nproc).
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
# DEBUG_FLAGS carries DWARF debug info INDEPENDENTLY of the sanitizer off-switch (so an empty
# SANITIZER_FLAGS still yields DWARF symbols). DWARF MUST be < 4 (Mayhem triage can't read >=4); clang-19's
# plain `-g` emits DWARF-5, so `-gdwarf-3` is explicit. Apply $DEBUG_FLAGS to the fuzz/harness/standalone
# builds (NOT the test/oracle build). Rust/Go carry the same intent via their language flags below.
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${RUST_DEBUG_FLAGS:=-C debuginfo=2 -C force-frame-pointers=yes -C llvm-args=-gdwarf-3}"
: "${GO_DEBUG_FLAGS:=-gcflags=all=-N -l}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
# COVERAGE_FLAGS: empty by default → no effect on the normal oracle build. Set it via the Dockerfile's
# `--build-arg COVERAGE_FLAGS="-fprofile-instr-generate -fcoverage-mapping"` to instrument the TEST
# build for source-coverage measurement (how much of the project the test suite actually exercises —
# a quality signal for the oracle; complements the anti-reward-hack sabotage check). APPEND it to the
# test build's compile+link flags in step 3 (NOT the fuzz build); after `test.sh` runs, merge with
# `llvm-profdata` and report with `llvm-cov`. Empty value is honored (`=`, not `:=`).
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS RUST_DEBUG_FLAGS GO_DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

: "${SPIRV_CROSS_DEP:=/opt/toolchains/deps/spirv-cross-f11ba9f0b21ba8fc15153d50a2a1ae31ab1cf8f7}"
[ -f "$SPIRV_CROSS_DEP/src/CMakeLists.txt" ] || { echo "missing SPIRV-Cross source in $SPIRV_CROSS_DEP (built by mayhem/Dockerfile)" >&2; exit 1; }
# Every build directory lives under build/, which upstream's .gitignore already covers (SPEC §6.2 item 16).
# -fsanitize=fuzzer-no-link puts SanCov on the library objects (the fuzzer link adds the runtime), so
# libFuzzer and Mayhem get coverage feedback from the project code and SPIRV-Cross, not only the harness.
FUZZ_FLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link"
# SPIRV-Cross's C API hands out opaque handles by static_cast-ing its internal objects to empty
# derived structs (spirv_cross_c.cpp, e.g. spvc_compiler_get_type_handle), which UBSan's vptr check
# reports on every call with any input. The parser also static_casts raw operand words to its enums
# (Decoration, StorageClass, SourceLanguage: spirv_parser.cpp:250/622/923/1041) before comparing or
# switching on them; UBSan's enum check reports each out-of-range word as a separate defect although it
# is never used as an index or size (decoration_word_offset is an unordered_map). Only these two checks
# are relaxed, only for SPIRV-Cross; ASan and the rest of UBSan still halt there. SPIRV-Cross's assert()s
# stay on (no -DNDEBUG): add_typed_id's `id < ids.size()` is the only guard before ids[id].
SPVC_FLAGS="$FUZZ_FLAGS -fno-sanitize=vptr,enum"
SPVC_LIBS="spirv-cross-c spirv-cross-hlsl spirv-cross-msl spirv-cross-cpp spirv-cross-reflect spirv-cross-glsl spirv-cross-core"

# 1) SPIRV-Cross with the fuzz flags. SDL_shadercross is a thin layer over SPIRV-Cross's C API: the
#    SPIR-V parser and the HLSL/MSL backends it drives are the code that reads the untrusted shader,
#    so it is instrumented too (built out of tree from the read-only deps/ source).
cmake -S "$SPIRV_CROSS_DEP/src" -B build/spirv-cross-fuzz -G Ninja -DCMAKE_BUILD_TYPE=Debug \
      -DCMAKE_C_FLAGS="$SPVC_FLAGS" -DCMAKE_CXX_FLAGS="$SPVC_FLAGS" \
      -DSPIRV_CROSS_SHARED=OFF -DSPIRV_CROSS_STATIC=ON -DSPIRV_CROSS_CLI=OFF \
      -DSPIRV_CROSS_ENABLE_TESTS=OFF -DSPIRV_CROSS_SKIP_INSTALL=OFF \
      -DCMAKE_INSTALL_PREFIX="$SRC/build/spirv-cross-fuzz/prefix"
cmake --build build/spirv-cross-fuzz -j"$MAYHEM_JOBS"
cmake --install build/spirv-cross-fuzz >/dev/null

# 2) The SDL_shadercross library itself, upstream's CMake, static, sanitized. DXC (the HLSL-source
#    path) is off: the vendored DirectXShaderCompiler is an LLVM fork (see the PR for why).
cmake -S . -B build/fuzz -G Ninja -DCMAKE_BUILD_TYPE=Debug \
      -DCMAKE_C_FLAGS="$FUZZ_FLAGS" -DCMAKE_CXX_FLAGS="$FUZZ_FLAGS" \
      -DSDLSHADERCROSS_DXC=OFF -DSDLSHADERCROSS_SHARED=OFF -DSDLSHADERCROSS_STATIC=ON \
      -DSDLSHADERCROSS_SPIRVCROSS_SHARED=OFF -DSDLSHADERCROSS_CLI=OFF -DSDLSHADERCROSS_INSTALL=OFF \
      -DCMAKE_PREFIX_PATH="$SRC/build/spirv-cross-fuzz/prefix"
cmake --build build/fuzz -j"$MAYHEM_JOBS"

spvc_fuzz_libs=()
for l in $SPVC_LIBS; do spvc_fuzz_libs+=("$SRC/build/spirv-cross-fuzz/prefix/lib/lib$l.a"); done

# 3) Harnesses: a libFuzzer binary and a run-once standalone reproducer each, LSan off at build time.
$CXX $FUZZ_FLAGS -c mayhem/lsan_off.cc -o build/fuzz/lsan_off.o
$CC $FUZZ_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o build/fuzz/standalone_main.o
for h in fuzz_transpile_hlsl fuzz_transpile_msl fuzz_reflect; do
  $CC $FUZZ_FLAGS -I"$SRC/include" -c "mayhem/harnesses/$h.c" -o "build/fuzz/$h.o"
  $CXX $FUZZ_FLAGS $LIB_FUZZING_ENGINE "build/fuzz/$h.o" build/fuzz/lsan_off.o \
       build/fuzz/libSDL3_shadercross.a "${spvc_fuzz_libs[@]}" -lSDL3 -lm -o "/mayhem/$h"
  $CXX $FUZZ_FLAGS "build/fuzz/$h.o" build/fuzz/standalone_main.o build/fuzz/lsan_off.o \
       build/fuzz/libSDL3_shadercross.a "${spvc_fuzz_libs[@]}" -lSDL3 -lm -o "/mayhem/$h-standalone"
done

# 4) Functional-test build with NORMAL flags: upstream's shadercross CLI, linked against the
#    uninstrumented SPIRV-Cross prebuilt in the image. mayhem/test.sh only runs it.
cmake -S . -B build/test -G Ninja -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_C_FLAGS="$COVERAGE_FLAGS" -DCMAKE_CXX_FLAGS="$COVERAGE_FLAGS" \
      -DCMAKE_EXE_LINKER_FLAGS="$COVERAGE_FLAGS" \
      -DSDLSHADERCROSS_DXC=OFF -DSDLSHADERCROSS_SHARED=OFF -DSDLSHADERCROSS_STATIC=ON \
      -DSDLSHADERCROSS_SPIRVCROSS_SHARED=OFF -DSDLSHADERCROSS_CLI=ON -DSDLSHADERCROSS_INSTALL=OFF \
      -DCMAKE_PREFIX_PATH="$SPIRV_CROSS_DEP"
cmake --build build/test -j"$MAYHEM_JOBS" --target shadercross

ls -la /mayhem/fuzz_transpile_hlsl /mayhem/fuzz_transpile_msl /mayhem/fuzz_reflect build/test/shadercross
