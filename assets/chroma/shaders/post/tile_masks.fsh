#version 450
#extension GL_ARB_separate_shader_objects : require
uniform sampler2D BandsSampler;
layout(location=0) out vec4 fragColor;
uint word(int x,int y) {
    return packUnorm4x8(texelFetch(BandsSampler,ivec2(x,y),0));
}
void main(){
    ivec2 p=ivec2(gl_FragCoord.xy);
    // X stores four 32-lamp bit sets per column. Row 144 stores depth intervals.
    if(p.y>=145) {
        if(p.x>=128)discard;
        uint occupied=0u;
        for (int i=0;i<4;++i) {
            uint mask=word(p.x*4+i,2)&word((p.y-145)*4+i,3);
            if(mask!=0u)occupied|=1u<<uint(i);
        }
        fragColor=unpackUnorm4x8(occupied);
        return;
    }
    if(p.y==144) {
        fragColor=texelFetch(BandsSampler,ivec2(p.x,4),0);
        return;
    }
    bool glow=p.y>=72;
    int v=(p.y-(glow?72:0))*4+(p.x&3);
    uint mask=word(p.x,glow?2:0)&word(v,glow?3:1);
    fragColor=unpackUnorm4x8(mask);
}
