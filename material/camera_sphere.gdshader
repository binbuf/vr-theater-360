shader_type spatial;
render_mode unshaded, cull_disabled;

// Data textures. Convert the two YUV samples to display color after blending.
uniform sampler2D front_y : filter_linear, repeat_disable;
uniform sampler2D front_uv : filter_linear, repeat_disable;
uniform sampler2D rear_y : filter_linear, repeat_disable;
uniform sampler2D rear_uv : filter_linear, repeat_disable;
uniform int camera_model = 0; // 0 X4, 1 MAX, 2 Osmo
// Same ring and four independent MAX strips as camera::Seam.
// First 384 rows hold geometry and exposure, then U, V and extra MAX half-width.
uniform vec4 seam_offsets[768];
uniform bool left_chroma = false;
uniform bool browser_rgb = false;
uniform bool p010 = false;
uniform bool chroma_alpha = false;
uniform bool full_range = true;
uniform bool level_horizon = true;
uniform float zoom = 1.0;
uniform mat3 horizon;
uniform mat3 orientation0;
uniform mat3 orientation1;
uniform vec4 center0;
uniform vec4 center1;
uniform vec4 distortion0;
uniform vec4 distortion1;
uniform vec2 tangent0;
uniform vec2 tangent1;
varying highp vec3 direction;

void vertex() {
    direction = VERTEX * vec3(1.0, -1.0, -1.0);
    if (zoom != 1.0) {
        float a = 1.0 - VERTEX.z;
        float b = (1.0 + VERTEX.z) * zoom * zoom;
        VERTEX = vec3(2.0 * zoom * VERTEX.xy, b-a) / (a+b);
    }
}

vec3 planes(bool rear, vec2 uv, vec2 chroma) {
    if (browser_rgb) return rear ? texture(rear_y,uv).rgb : texture(front_y,uv).rgb;
    vec4 c = rear ? texture(rear_uv, chroma) : texture(front_uv, chroma);
    float luma = rear ? texture(rear_y, uv).r : texture(front_y, uv).r;
    // Godot 4.8 wraps RD R8G8_UNORM as luminance-alpha. ImageTexture
    // RG8 and the RD 16-bit path preserve the green channel instead.
    return vec3(luma, chroma_alpha ? c.ra : c.rg);
}

vec3 lens(vec3 ray, bool rear) {
    vec3 d = rear ? orientation1 * ray : orientation0 * ray;
    vec4 c = rear ? center1 : center0;
    vec4 k = rear ? distortion1 : distortion0;
    vec2 p;
    if (camera_model == 0) {
        vec2 q = d.xy / (d.z + k.w);
        vec2 t = rear ? tangent1 : tangent0;
        float r = dot(q,q);
        p = q * (1.0 + r*(k.x + r*(k.y + r*k.z)));
        p += 2.0*t*q.x*q.y + t.yx * (r + 2.0*q*q);
    } else {
        float r = length(d.xy);
        float theta = atan(r, d.z);
        float t = theta*theta;
        float radius = theta*(1.0+t*(k.x+t*(k.y+t*(k.z+t*k.w))));
        float deg = degrees(theta);
        if (deg > 55.0) {
            // Same OQ101 rim fit as OsmoLens::project.
            float a = (deg-75.0)/25.0;
            float rim = 1.41936423+a*(0.50767219-a*(0.03204470+a*(0.05193196+
                        a*(0.02653228+a*0.00621566))));
            radius = mix(radius,rim,min(1.0,(deg-55.0)/10.0));
        }
        p = d.xy * (radius/max(r,0.0000001));
    }
    vec2 uv = c.xy + c.zw*p;
    float dx = left_chroma ? 0.5/(camera_model == 0 ? 3840.0 : 1920.0) : 0.0;
    return planes(rear,uv,uv+vec2(dx,0.0));
}

vec3 max_tile(bool second, vec2 px, float start, float end) {
    vec2 size = vec2(4096.0,1344.0);
    vec2 chroma = clamp(px+vec2(left_chroma ? 0.5 : 0.0,0.0),vec2(start+1.0,1.0),vec2(end-1.0,1343.0));
    return planes(second,px/size,chroma/size);
}

vec3 bt709_rgb(float y, vec2 uv) {
    return y+vec3(1.5748*uv.y, -0.187324*uv.x-0.468124*uv.y,1.8556*uv.x);
}

vec3 seam_shift(float bias, vec2 chroma, float weight) {
    // Browser samples are already RGB. Native samples are still YUV codes.
    vec3 delta = browser_rgb ? bt709_rgb(bias,chroma) : vec3(bias,chroma);
    return delta * (0.5*weight / (p010 ? 65535.0/256.0 : 255.0));
}

vec3 max_eac(vec3 ray) {
    vec3 a = abs(ray);
    bool second = false;
    int face = 1;
    vec2 q;
    if (a.z >= max(a.x,a.y)) {
        second = ray.z < 0.0;
        q = (second ? -ray.yx : ray.xy) / a.z;
    } else if (a.x >= a.y) {
        face = ray.x > 0.0 ? 2 : 0;
        q = vec2(face == 2 ? -ray.z : ray.z, ray.y)/a.x;
    } else {
        second = true;
        face = ray.y > 0.0 ? 0 : 2;
        q = vec2(face == 2 ? ray.z : -ray.z,-ray.x)/a.y;
    }
    vec2 f = 0.5 + (2.0/PI)*atan(q);
    float y = clamp(1344.0*f.y,0.5,1343.5);
    if (face == 1) {
        return max_tile(second, vec2(1376.0+clamp(1344.0*f.x,0.5,1343.5),y),1376.0,2720.0);
    }
    float start = face == 2 ? 2720.0 : 0.0;
    float x = clamp(1312.0*f.x,0.5,1311.5);
    float d = x-656.0;
    if (abs(d) >= 128.0) {
        float copy_start = start + (d > 0.0 ? 688.0 : 0.0);
        return max_tile(second,vec2(start+x+(d > 0.0 ? 64.0 : 0.0),y),copy_start,copy_start+688.0);
    }
    int base = (second ? 192 : 0) + (face == 2 ? 96 : 0);
    float row = (y-0.5)*95.0/1343.0;
    int i = base+int(row);
    int j = min(i+1,base+95);
    vec4 field = mix(seam_offsets[i],seam_offsets[j],fract(row));
    vec3 adjust = mix(seam_offsets[384+i].xyz,seam_offsets[384+j].xyz,fract(row));
    float weight = 1.0-smoothstep(0.0,128.0,abs(d));
    vec3 correction = seam_shift(field.z,adjust.xy,weight);
    float feather = min(2.5+adjust.z,30.5-abs(field.w)-abs(field.x));
    float delta = field.x*weight;
    float arc = weight*field.y;
    vec2 px = vec2(start+x+delta,clamp(y+arc,0.5,1343.5));
    vec2 repeated = vec2(start+x+64.0-delta,clamp(y-arc,0.5,1343.5));
    d -= field.w;
    if (d <= -feather) return (max_tile(second,px,start,start+688.0)+correction);
    if (d >= feather) return (max_tile(second,repeated,start+688.0,start+1376.0)-correction);
    return mix((max_tile(second,px,start,start+688.0)+correction),
               (max_tile(second,repeated,start+688.0,start+1376.0)-correction),smoothstep(-feather,feather,d));
}

vec3 shifted(vec3 ray, vec2 delta) {
    float z = ray.z+delta.x;
    float c = cos(delta.y);
    float s = sin(delta.y);
    vec2 xy = mat2(vec2(c,s),vec2(-s,c))*ray.xy;
    return vec3(xy*sqrt((1.0-z*z)/(1.0-ray.z*ray.z)),z);
}

vec3 stitched(vec3 ray) {
    if (abs(ray.z) >= 0.16) return lens(ray,ray.z < 0.0);
    float row = fract(atan(ray.y,ray.x)/TAU)*384.0;
    int i = int(row);
    i = i%384;
    int j = (i+1)%384;
    vec4 field = mix(seam_offsets[i],seam_offsets[j],fract(row));
    vec2 delta = field.xy;
    vec2 chroma = mix(seam_offsets[384+i].xy,seam_offsets[384+j].xy,fract(row));
    float weight = 1.0-smoothstep(0.0,0.16,abs(ray.z));
    vec3 correction = seam_shift(field.z,chroma,weight);
    delta *= weight;
    float distance_to_cut = ray.z-field.w;
    if (distance_to_cut >= 0.0025) return (lens(shifted(ray,delta),false)+correction);
    if (distance_to_cut <= -0.0025) return (lens(shifted(ray,-delta),true)-correction);
    return mix((lens(shifted(ray,delta),false)+correction),(lens(shifted(ray,-delta),true)-correction),
               smoothstep(-0.0025,0.0025,-distance_to_cut));
}

void fragment() {
    vec3 ray = normalize(direction);
    if (level_horizon) ray = horizon*ray;
    vec3 raw;
    if (camera_model == 1) raw = max_eac(ray);
    else raw = stitched(ray);
    vec3 codes = raw * (p010 ? 65535.0/256.0 : 255.0);
    float y = full_range ? codes.x/(p010 ? 255.75 : 255.0) : (codes.x-16.0)/219.0;
    vec2 uv = (codes.yz-128.0)/(full_range ? (p010 ? 255.75 : 255.0) : 224.0);
    vec3 rgb = clamp(bt709_rgb(y,uv),0.0,1.0);
    if (browser_rgb) rgb = raw;
    if (!OUTPUT_IS_SRGB) {
        rgb = mix(rgb/12.92,pow((rgb+0.055)/1.055,vec3(2.4)),greaterThan(rgb,vec3(0.04045)));
    }
    ALBEDO = rgb;
}
