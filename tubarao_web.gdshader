shader_type spatial;
// Cores nos vértices e o nado feito na placa, sem ossos.
render_mode diffuse_lambert, specular_disabled, cull_disabled;

uniform float fase = 0.0;
uniform float forca = 0.25;
uniform float luz = 1.0;

void vertex() {
	float cauda = clamp((VERTEX.z + 1.5) / 4.5, 0.0, 1.0);
	VERTEX.x += sin(fase - VERTEX.z * 0.9) * forca * cauda * cauda;
}

void fragment() {
	vec3 pele = min(COLOR.rgb * 1.5 + vec3(0.05, 0.07, 0.09), vec3(1.0));
	ALBEDO = pele;
	EMISSION = pele * 0.3 * luz; // aparece mesmo por baixo da água
}
