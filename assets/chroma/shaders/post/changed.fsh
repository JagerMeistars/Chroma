#version 450
#extension GL_ARB_separate_shader_objects : require
layout(location=0) out vec4 fragColor;
uniform sampler2D CellSampler;
uniform sampler2D OldCellSampler;
uniform sampler2D WindowSampler;
void main() {
    // A fixed toroidal window was allowed to write exactly one 1024x256
    // strip. Compare every byte of this strip before the history copy.
    // An invalid or translated window always triggers a full refresh below.
    uint frame=packUnorm4x8(texelFetch(WindowSampler,ivec2(4,0),0));
    ivec2 q=ivec2(gl_FragCoord.xy);
    ivec2 p=ivec2(q.x+128*(q.y&7),256*int(frame&7u)+(q.y>>3));
    bool dirty=false;
    for(int i=0;i<16;++i,p.y+=16) {
        vec4 a=texelFetch(CellSampler,p,0);
        vec4 b=texelFetch(OldCellSampler,p,0);
        dirty=dirty||any(notEqual(a,b));
    }
    fragColor=vec4(dirty?1.0:0.0);
}
