#version 450
#extension GL_ARB_separate_shader_objects : require
layout(location=0) out vec4 fragColor;
uniform sampler2D ChangedSampler;
void main(){
    int x=int(gl_FragCoord.x);
    float flag=0.0;
    for(int i=0;i<128;++i) flag=max(flag,texelFetch(ChangedSampler,ivec2(x,i),0).r);
    fragColor=vec4(flag);
}
