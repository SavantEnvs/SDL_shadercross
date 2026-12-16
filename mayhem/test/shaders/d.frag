#version 450
layout(location=0) in flat ivec2 a; layout(location=1) in flat uvec3 b; layout(location=2) in float c;
layout(location=0) out vec4 o0; layout(location=1) out ivec4 o1;
layout(set=2, binding=0) uniform sampler2DArray arr; layout(set=2, binding=1) uniform samplerCube cube;
layout(set=2, binding=2, std430) readonly buffer SB { vec4 v[]; } sb;
void main(){ vec4 t = texture(arr, vec3(c,c,a.x)) + texture(cube, vec3(c)) + sb.v[b.x]; o0 = t; o1 = ivec4(a, int(b.y), 1); }
