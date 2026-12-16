#!/usr/bin/env bash
#
# mayhem/test.sh — known-answer tests of upstream's shadercross CLI (built by mayhem/build.sh with
# normal flags). Upstream's own test/main.c only exercises the HLSL->DXBC/DXIL/SPIR-V path, which needs
# DXC (not built here), so this suite checks the SPIR-V paths instead: reflection JSON (exact golden
# lines), SPIR-V -> HLSL / MSL (declarations the translation must contain), and rejection of a
# truncated module. Inputs are mayhem/test/shaders/*.spv (compiled from the .vert/.frag/.comp beside
# them with glslangValidator -V). exit 0 = pass. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

X="$SRC/build/test/shadercross"
S="$SRC/mayhem/test/shaders"
[ -x "$X" ] || { echo "missing $X — mayhem/build.sh did not build the CLI" >&2; exit 1; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/shadercross-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

passed=0; failed=0
ok()   { echo "PASS: $1"; passed=$((passed + 1)); }
bad()  { echo "FAIL: $1"; failed=$((failed + 1)); }

# expect_exact <name> <shader.spv> <dest> <stage> <expected whole output>
expect_exact() {
  local name="$1" in="$2" dest="$3" stage="$4" want="$5" out="$WORK/$1.out"
  rm -f "$out"
  if "$X" "$S/$in" -s SPIRV -d "$dest" -t "$stage" -o "$out" >"$WORK/$name.log" 2>&1 \
     && [ -f "$out" ] && [ "$(cat "$out")" = "$want" ]; then ok "$name"
  else bad "$name"; cat "$WORK/$name.log"; [ -f "$out" ] && { echo "got:"; cat "$out"; }; fi
}

# expect_contains <name> <shader.spv> <dest> <stage> <line>...  (each line must appear verbatim)
expect_contains() {
  local name="$1" in="$2" dest="$3" stage="$4" out="$WORK/$1.out"; shift 4
  rm -f "$out"
  if ! "$X" "$S/$in" -s SPIRV -d "$dest" -t "$stage" -o "$out" >"$WORK/$name.log" 2>&1 || [ ! -f "$out" ]; then
    bad "$name"; cat "$WORK/$name.log"; return
  fi
  local l
  for l in "$@"; do
    grep -qF -- "$l" "$out" || { bad "$name (missing: $l)"; cat "$out"; return; }
  done
  ok "$name"
}

expect_exact reflect_vertex a.vert.spv JSON vertex \
  '{ "samplers": 0, "storage_textures": 0, "storage_buffers": 0, "uniform_buffers": 1, "inputs": [{ "name": "inUV", "type": "float2", "location": 1 }, { "name": "inColor", "type": "float4", "location": 2 }, { "name": "inPos", "type": "float3", "location": 0 }], "outputs": [{ "name": "outUV", "type": "float2", "location": 0 }, { "name": "outColor", "type": "float4", "location": 1 }] }'
expect_exact reflect_fragment b.frag.spv JSON fragment \
  '{ "samplers": 2, "storage_textures": 0, "storage_buffers": 0, "uniform_buffers": 1, "inputs": [{ "name": "inColor", "type": "float4", "location": 1 }, { "name": "inUV", "type": "float2", "location": 0 }], "outputs": [{ "name": "fragColor", "type": "float4", "location": 0 }] }'
expect_exact reflect_fragment_types d.frag.spv JSON fragment \
  '{ "samplers": 2, "storage_textures": 0, "storage_buffers": 1, "uniform_buffers": 0, "inputs": [{ "name": "c", "type": "float", "location": 2 }, { "name": "a", "type": "int2", "location": 0 }, { "name": "b", "type": "uint3", "location": 1 }], "outputs": [{ "name": "o0", "type": "float4", "location": 0 }, { "name": "o1", "type": "int4", "location": 1 }] }'
expect_exact reflect_compute c.comp.spv JSON compute \
  '{ "samplers": 0, "readonly_storage_textures": 1, "readonly_storage_buffers": 1, "readwrite_storage_textures": 1, "readwrite_storage_buffers": 1, "uniform_buffers": 1, "threadcount_x": 8, "threadcount_y": 4, "threadcount_z": 2 }'

expect_contains hlsl_fragment b.frag.spv HLSL fragment \
  'cbuffer Params : register(b0, space3)' \
  'Texture2D<float4> tex0 : register(t0, space2);' \
  'SamplerState _tex1_sampler : register(s1, space2);' \
  'float4 fragColor : SV_Target0;'
expect_contains hlsl_compute c.comp.spv HLSL compute \
  'cbuffer Params : register(b0, space2)' \
  'RWByteAddressBuffer outbuf : register(u1, space1);' \
  'ByteAddressBuffer inbuf : register(t1, space0);' \
  'Texture2D<float4> inImg : register(t0, space0);' \
  '[numthreads(8, 4, 2)]'
expect_contains msl_vertex a.vert.spv MSL vertex \
  '#include <metal_stdlib>' \
  'float3 inPos [[attribute(0)]];' \
  'vertex main0_out main0(main0_in in [[stage_in]], constant UBO& ubo [[buffer(0)]])'
expect_contains msl_compute c.comp.spv MSL compute \
  'kernel void main0(constant Params& params [[buffer(0)]], device InBuf& inbuf [[buffer(1)]], device OutBuf& outbuf [[buffer(2)]], texture2d<float> inImg [[texture(0)]], texture2d<float, access::write> outImg [[texture(1)]], uint3 gl_GlobalInvocationID [[thread_position_in_grid]])'
expect_contains msl_fragment d.frag.spv MSL fragment \
  'fragment main0_out main0(main0_in in [[stage_in]], const device SB& sb [[buffer(0)]], texture2d_array<float> arr [[texture(0)]], texturecube<float> cube [[texture(1)]], sampler arrSmplr [[sampler(0)]], sampler cubeSmplr [[sampler(1)]])'

# A truncated module must be rejected with SPIRV-Cross's parse error and no output file.
head -c 100 "$S/a.vert.spv" > "$WORK/trunc.spv"
if "$X" "$WORK/trunc.spv" -s SPIRV -d HLSL -t vertex -o "$WORK/trunc.hlsl" >"$WORK/trunc.log" 2>&1; then
  bad "reject_truncated (accepted)"
elif grep -qF 'spvc_context_parse_spirv failed' "$WORK/trunc.log"; then
  ok "reject_truncated"
else
  bad "reject_truncated (wrong error)"; cat "$WORK/trunc.log"
fi

emit_ctrf "shadercross-cli-kat" "$passed" "$failed" 0
