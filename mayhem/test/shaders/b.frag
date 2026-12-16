#version 450
layout(location=0) in vec2 inUV;
layout(location=1) in vec4 inColor;
layout(location=0) out vec4 fragColor;
layout(set=2, binding=0) uniform sampler2D tex0;
layout(set=2, binding=1) uniform sampler2D tex1;
layout(set=3, binding=0) uniform Params { float mixv; } params;
void main(){ fragColor = inColor * mix(texture(tex0,inUV), texture(tex1,inUV), params.mixv); }
