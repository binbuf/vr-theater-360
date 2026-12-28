// Idle projection. The water mirrors the same ridges as the sky above it.
shader_type spatial;
render_mode unshaded, fog_disabled;

float hash(vec2 p) {
	vec3 v = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	v += dot(v, v.yzx + 33.33);
	return fract((v.x + v.y) * v.z);
}

float noise2d(vec2 p) {
	vec2 i = floor(p);
	vec2 f = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return mix(mix(hash(i), hash(i + vec2(1,0)), f.x),
		mix(hash(i + vec2(0,1)), hash(i + vec2(1)), f.x), f.y);
}

void fragment() {
	vec2 p = vec2((UV.x - 0.5) * 1.77778, 0.675 - UV.y);
	float depth = max(0.0, -p.y);
	float ripple = noise2d(p * vec2(19, 450)) - 0.5;
	p.y = abs(p.y) + depth * ripple * 0.48;
	p.x += depth * ripple * 0.36;
	float d = length(p - vec2(0.0, 0.272));
	vec3 sky = mix(vec3(1.0, 0.485, 0.28), vec3(0.025, 0.10, 0.21),
			smoothstep(0.015, 0.72, p.y + abs(p.x)*0.21));
	sky += vec3(0.78, 0.37, 0.08) * exp(-d*4.6);
	vec2 star = p * 104.0;
	sky += smoothstep(0.95, 1.0, hash(floor(star))) * (1.0-smoothstep(0.01, 0.175,
			length(fract(star)-0.5))) * smoothstep(0.27,0.57,p.y);
	sky = mix(sky, vec3(1.0, 0.974, 0.81), 1.0-smoothstep(0.118,0.121,d));
	for (int i = 0; i < 6; i++) {
		float k = float(i);
		float x = p.x + k*3.07;
		float ridge = 0.16 - k*0.042 + abs(p.x + 0.16*sin(k*4.0)) * (0.19 + k*0.046);
		ridge += (noise2d(vec2(x * 5.0, k))-0.5)*0.18;
		ridge += (noise2d(vec2(x * 23.0, k))-0.5)*0.054;
		ridge += (noise2d(vec2(x * 99.0, k))-0.5)*0.014;
		ridge += noise2d(vec2(x * 580.0, k)) * (0.003 + k*k*0.0009);
		vec3 mountain = mix(vec3(0.53,0.356,0.395), vec3(0.026,0.125,0.188), smoothstep(-1.0,3.3,k));
		mountain *= 1.0 - 0.66*smoothstep(3.0,5.0,k);
		mountain += vec3(0.75,0.34,0.16) * exp(-d*5.0-k*0.42);
		mountain += vec3(0.15,0.24,0.27)*smoothstep(0.0,0.195,ridge-p.y)*(1.0-k/5.0);
		sky = mix(sky, mountain, 1.0-smoothstep(ridge, ridge+0.003, p.y));
	}
	if (depth > 0.0) {
		sky *= vec3(0.78,0.88,0.93) + ripple * 0.31;
		sky += vec3(1,0.66,0.32) * exp(-abs(p.x)*9.0) * smoothstep(0.16,0.48,ripple);
	}
	sky *= 1.0 - 0.35*dot(UV-0.5,UV-0.5);
	ALBEDO = OUTPUT_IS_SRGB ? sky : pow(max(sky,vec3(0)),vec3(2.2));
}
