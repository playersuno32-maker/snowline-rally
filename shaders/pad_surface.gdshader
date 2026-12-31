shader_type spatial;
render_mode diffuse_burley;
uniform sampler2D albedo_tex : source_color,filter_linear_mipmap_anisotropic,repeat_enable;
uniform sampler2D detail_tex : filter_linear_mipmap,repeat_enable;
uniform float period=1.0;
uniform float relief_strength : hint_range(0.,1.)=.65;
uniform float specular_level : hint_range(0.,1.)=.20;
uniform float macro_amount : hint_range(0.,.25)=.06;
uniform float color_gain : hint_range(.3,1.2)=1.;
uniform vec3 average_srgb=vec3(.25);
uniform vec3 color_tint=vec3(1.0);
varying vec2 position_m;
float hash2(vec2 p){
 return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);
}
float smooth_noise(vec2 p){
 vec2 i=floor(p);vec2 f=fract(p);f=f*f*(3.0-2.0*f);
 return mix(mix(hash2(i),hash2(i+vec2(1.,0.)),f.x),
 mix(hash2(i+vec2(0.,1.)),hash2(i+vec2(1.,1.)),f.x),f.y);
}
void vertex(){
 position_m=UV;
}
void fragment(){
 // One shared shader for all four actual top surfaces, 2 material
 // texture reads. RG=packed height-derived tangent normal, B=roughness.
 float broad=smooth_noise(position_m*.29+vec2(19.4,-3.7));
 float regional=smooth_noise(position_m*.095+vec2(-2.8,14.9));
 // Smoothly drift the repeat phase over metres, avoiding a tiled carpet.
 vec2 warp=(vec2(broad,regional)-.5)*.72;
 vec2 sample_uv=position_m/period+warp;
 vec3 color=texture(albedo_tex,sample_uv).rgb;
 vec3 data=texture(detail_tex,sample_uv).rgb;
 // At long distance fade grain-level contrast to the source tile mean,
 // retaining genuine broad material variation without repeating stripes.
 float far_blend=smoothstep(14.,55.,length(VERTEX))*.93;
 vec3 mean_color=OUTPUT_IS_SRGB?average_srgb:pow(average_srgb,vec3(2.2));
 color=mix(color,mean_color,far_blend);
 vec2 xy=data.rg*2.-1.;
 float nz=sqrt(max(.02,1.-dot(xy,xy)));
 NORMAL_MAP=vec3(xy,nz)*.5+.5;
 NORMAL_MAP_DEPTH=relief_strength*(1.-far_blend);
 float macro=.50*broad+.50*regional;
 float variation=1.-macro_amount+macro_amount*2.*macro;
 vec3 gain=color_tint*(variation*color_gain);
 ALBEDO=color*(OUTPUT_IS_SRGB?gain:pow(gain,vec3(2.2)));
 ROUGHNESS=clamp(data.b,.18,.97);
 METALLIC=0.;SPECULAR=specular_level;
}
