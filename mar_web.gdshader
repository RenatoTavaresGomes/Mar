shader_type spatial;
// Mar plano e barato: três senos, sem luz nem textura. De perto deixa ver os tubarões por baixo.
render_mode unshaded, cull_disabled, shadows_disabled;

uniform vec3 funda : source_color = vec3(0.01, 0.20, 0.34);
uniform vec3 clara : source_color = vec3(0.05, 0.50, 0.56);
uniform vec3 horizonte : source_color = vec3(0.68, 0.82, 0.88);
uniform float luz = 1.0;

varying vec2 chao;
varying float longe;

void vertex() {
	vec3 mundo = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	chao = mundo.xz;
	longe = length(mundo - CAMERA_POSITION_WORLD);
}

void fragment() {
	float t = TIME;
	float a = sin(chao.x * 0.21 + t * 0.9 + sin(chao.y * 0.13 + t * 0.5) * 1.7);
	float b = sin(chao.y * 0.34 - t * 1.2 + sin(chao.x * 0.19 - t * 0.4) * 1.9);
	float onda = (a + b) * 0.25 + 0.5;
	vec3 cor = mix(funda, clara, onda * onda);
	float crista = smoothstep(0.93, 1.0, onda + 0.06 * sin(chao.x * 1.7 + chao.y * 1.3 + t));
	cor = mix(cor, vec3(0.85, 0.95, 0.96), crista * 0.55 * (1.0 - smoothstep(60.0, 180.0, longe)));
	ALBEDO = mix(cor * luz, horizonte, smoothstep(120.0, 420.0, longe));
	ALPHA = mix(0.45, 1.0, max(crista * 0.7, smoothstep(25.0, 120.0, longe)));
}
