class_name Bordo
extends Node3D
## O que está a bordo: o jogador do VR, o rifle, o canhão e os arpões. É filho do rebocador.
## Os arpões voam aqui em relação ao barco e, quando acertam, ficam presos no tubarão.

enum Item { CABECA = 20, MAO_ESQUERDA, MAO_DIREITA, RIFLE, CANHAO, PES, ARPAO_CANHAO = 30, ARPAO_RIFLE = 50 } # igual ao NetworkManager.gd
enum Solto { A_BORDO, VOANDO, NO_TUBARAO = 10 }

const BOCA := Vector3(0.0, 0.025, -0.8)
const RISCO_DURA := 1.5 # segundos, contados do disparo, até o caminho do tiro sumir
const COR_DO_COLETE := Color(1.0, 0.42, 0.05)
const COR_DA_PELE := Color(0.85, 0.62, 0.47)

var tubaroes: Array[Node3D] = []
var largura_do_risco := 0.3 # de longe precisa ser grosso para aparecer

var _coisas := {} # número do item -> {no, pos, giro, vel, idade, estado, chegou}
var _pacote := 0
var _corpo := MeshInstance3D.new()
var _bracos: Array[MeshInstance3D] = []
var _marca := Label3D.new()
var _clarao := MeshInstance3D.new()
var _clarao_idade := 1.0


func _ready() -> void:
	_criar_boneco()
	_guardar_no(Item.RIFLE, _arma(1.0))
	_guardar_no(Item.CANHAO, _arma(2.0))


## Cabeça do jogador no mundo. Só vale depois do primeiro pacote.
func cabeca() -> Node3D:
	return _coisas[Item.CABECA].no


func tem_jogador() -> bool:
	return cabeca().visible


func mostrar_marca(ligar: bool) -> void:
	_marca.visible = ligar and tem_jogador()


func comecar_pacote() -> void:
	_pacote += 1


func receber(item: int, estado: int, pos: Vector3, giro: Vector3) -> void:
	if not _coisas.has(item):
		if item < Item.ARPAO_CANHAO:
			return
		_guardar_no(item, _criar_arpao())
		var linha := BoxMesh.new()
		linha.size = Vector3.ONE
		_coisas[item].risco = _malha(linha, Color(1.0, 0.97, 0.85, 0.75), true)
		_coisas[item].merge({"origem": Vector3.ZERO, "fim": Vector3.ZERO, "tinta": 0.0})
		add_child(_coisas[item].risco)
	var coisa: Dictionary = _coisas[item]
	var novo: bool = not coisa.no.visible or coisa.estado != estado
	if item >= Item.ARPAO_CANHAO and novo:
		_trocar_estado(coisa, item, estado, pos, giro)
	elif novo:
		coisa.no.position = pos
		coisa.no.quaternion = Quaternion.from_euler(giro)
	elif estado == Solto.VOANDO and item >= Item.ARPAO_CANHAO:
		coisa.vel = (pos - coisa.pos) / maxf(coisa.idade, 0.02)
	coisa.estado = estado
	coisa.pos = pos
	coisa.giro = giro
	coisa.idade = 0.0
	coisa.chegou = _pacote
	coisa.no.visible = true


## O que não veio no pacote não existe mais.
func terminar_pacote() -> void:
	for coisa: Dictionary in _coisas.values():
		if coisa.chegou != _pacote:
			coisa.no.visible = false


func _process(delta: float) -> void:
	for item: int in _coisas:
		var coisa: Dictionary = _coisas[item]
		if not coisa.no.visible:
			continue
		coisa.idade += delta
		var voando: bool = item >= Item.ARPAO_CANHAO and coisa.estado == Solto.VOANDO
		var alvo: Vector3 = coisa.pos + (coisa.vel * minf(coisa.idade, 0.15) if voando else Vector3.ZERO)
		var peso := 1.0 - exp(-(30.0 if voando else 16.0) * delta)
		coisa.no.position = coisa.no.position.lerp(alvo, peso)
		coisa.no.quaternion = coisa.no.quaternion.slerp(Quaternion.from_euler(coisa.giro), peso)
	for item: int in _coisas:
		if item >= Item.ARPAO_CANHAO:
			_riscar(_coisas[item], delta)
	_mover_corpo()
	_clarao_idade += delta * 4.0
	_clarao.visible = _clarao_idade < 1.0
	_clarao.scale = Vector3.ONE * (0.2 + _clarao_idade * 0.7)
	(_clarao.material_override as StandardMaterial3D).albedo_color.a = 0.6 * (1.0 - clampf(_clarao_idade, 0.0, 1.0))


# O caminho do tiro, da boca da arma até o arpão.
func _riscar(coisa: Dictionary, delta: float) -> void:
	var risco: MeshInstance3D = coisa.risco
	if coisa.no.visible and coisa.estado == Solto.VOANDO:
		coisa.fim = coisa.no.position
	coisa.tinta -= delta / RISCO_DURA
	var trecho: Vector3 = coisa.fim - coisa.origem
	risco.visible = coisa.tinta > 0.0 and trecho.length() > 0.1
	if not risco.visible:
		return
	(risco.material_override as StandardMaterial3D).albedo_color.a = 0.75 * coisa.tinta
	var rumo := trecho.normalized()
	risco.transform = Transform3D(Basis.looking_at(rumo, Vector3.RIGHT if absf(rumo.y) > 0.98 else Vector3.UP), coisa.origem + trecho * 0.5)
	risco.scale = Vector3(largura_do_risco, largura_do_risco, trecho.length())


func _trocar_estado(coisa: Dictionary, item: int, estado: int, pos: Vector3, giro: Vector3) -> void:
	var no: Node3D = coisa.no
	var dono: Node3D = tubaroes[estado - Solto.NO_TUBARAO] if estado >= Solto.NO_TUBARAO and estado - Solto.NO_TUBARAO < tubaroes.size() else self
	if no.get_parent() != dono:
		no.reparent(dono, false)
	no.position = pos
	no.quaternion = Quaternion.from_euler(giro)
	# Maior que o real quando sai da arma, para ser visto de longe.
	(no.get_node(^"Forma") as Node3D).scale = Vector3.ONE * (3.0 if estado == Solto.VOANDO else (2.0 if estado >= Solto.NO_TUBARAO or item < Item.ARPAO_RIFLE else 1.0))
	if estado != Solto.VOANDO:
		return
	coisa.vel = no.basis * Vector3(0.0, 0.0, -60.0)
	var arma: Node3D = _coisas[Item.RIFLE if item >= Item.ARPAO_RIFLE else Item.CANHAO].no
	if arma.visible:
		no.position = arma.transform * (BOCA * (1.0 if item >= Item.ARPAO_RIFLE else 2.0))
	coisa.tinta = 1.0
	coisa.origem = no.position
	coisa.fim = no.position
	_clarao.position = no.position
	_clarao_idade = 0.0


func _mover_corpo() -> void:
	var no_topo := cabeca()
	var pes: Node3D = _coisas[Item.PES].no
	_corpo.visible = no_topo.visible and pes.visible
	_marca.position = no_topo.position + Vector3.UP * 1.5
	if not _corpo.visible:
		_marca.visible = false
	var ombros := no_topo.position - Vector3.UP * 0.14
	var altura := maxf(ombros.y - pes.position.y, 0.5)
	_corpo.position = (ombros + Vector3(no_topo.position.x, pes.position.y, no_topo.position.z)) * 0.5
	_corpo.scale = Vector3(1.0, altura, 1.0)
	var frente := no_topo.basis.z
	_corpo.rotation.y = atan2(frente.x, frente.z)
	for i in 2:
		var mao: Node3D = _coisas[Item.MAO_ESQUERDA + i].no
		_bracos[i].visible = _corpo.visible and mao.visible
		if _bracos[i].visible:
			var ombro := ombros + Basis(Vector3.UP, _corpo.rotation.y) * Vector3(-0.22 if i == 0 else 0.22, -0.14, 0.0)
			var ate := mao.position - ombro
			if ate.length() > 0.05:
				_bracos[i].transform = Transform3D(Basis.looking_at(ate, Vector3.RIGHT if absf(ate.normalized().y) > 0.98 else Vector3.UP), ombro + ate * 0.5)
				_bracos[i].scale = Vector3(1.0, 1.0, ate.length())


func _guardar_no(item: int, no: Node3D) -> void:
	no.visible = false
	add_child(no)
	_coisas[item] = {"no": no, "pos": Vector3.ZERO, "giro": Vector3.ZERO, "vel": Vector3.ZERO, "idade": 0.0, "estado": -1, "chegou": 0}


# --- Formas -----------------------------------------------------------------

func _criar_boneco() -> void:
	var topo := Node3D.new()
	var bola := SphereMesh.new()
	bola.radius = 0.13
	bola.height = 0.28
	bola.radial_segments = 14
	bola.rings = 7
	topo.add_child(_malha(bola, COR_DA_PELE))
	var oculos := BoxMesh.new()
	oculos.size = Vector3(0.2, 0.11, 0.12)
	var visor := _malha(oculos, Color(0.92, 0.94, 0.96))
	visor.position = Vector3(0.0, 0.02, -0.11)
	topo.add_child(visor)
	_guardar_no(Item.CABECA, topo)
	_guardar_no(Item.PES, Node3D.new())
	var mao := SphereMesh.new()
	mao.radius = 0.06
	mao.height = 0.12
	mao.radial_segments = 8
	mao.rings = 4
	var braco := BoxMesh.new()
	braco.size = Vector3(0.1, 0.1, 1.0)
	for item in [Item.MAO_ESQUERDA, Item.MAO_DIREITA]:
		_guardar_no(item, _malha(mao, COR_DA_PELE))
		_bracos.append(_malha(braco, COR_DO_COLETE))
		add_child(_bracos[-1])
	var tronco := CylinderMesh.new()
	tronco.top_radius = 0.23
	tronco.bottom_radius = 0.16
	tronco.height = 1.0
	tronco.radial_segments = 12
	tronco.rings = 0
	_corpo = _malha(tronco, COR_DO_COLETE)
	add_child(_corpo)
	_marca.text = "VR"
	_marca.font_size = 40
	_marca.outline_size = 14
	_marca.modulate = Color(1.0, 0.7, 0.2)
	_marca.outline_modulate = Color(0.0, 0.0, 0.0, 0.8)
	_marca.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_marca.fixed_size = true
	_marca.pixel_size = 0.0016
	_marca.no_depth_test = true # aparece mesmo com você dentro da cabine
	_marca.render_priority = 10
	_marca.outline_render_priority = 9
	add_child(_marca)
	var fumaca := SphereMesh.new()
	fumaca.radius = 0.7
	fumaca.height = 1.4
	fumaca.radial_segments = 12
	fumaca.rings = 6
	_clarao = _malha(fumaca, Color(1.0, 0.95, 0.8, 0.75), true)
	add_child(_clarao)


func _arma(tamanho: float) -> Node3D:
	var no := Node3D.new()
	no.add_child(_modelo(preload("res://rifle_arpao.glb"), tamanho))
	return no


func _criar_arpao() -> Node3D:
	var no := Node3D.new()
	var forma := _modelo(preload("res://arpao.glb"), 1.0)
	forma.name = "Forma"
	no.add_child(forma)
	return no


func _modelo(cena: PackedScene, tamanho: float) -> Node3D:
	var no := cena.instantiate() as Node3D
	no.scale = Vector3.ONE * tamanho
	for malha: MeshInstance3D in no.find_children("*", "MeshInstance3D", true, false):
		for i in malha.mesh.get_surface_count():
			var material := malha.mesh.surface_get_material(i) as BaseMaterial3D
			if material != null: # sem reflexo do céu, metal ficaria preto
				material.metallic = 0.0
				material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return no


func _malha(forma: Mesh, cor: Color, luz_propria: bool = false) -> MeshInstance3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = cor
	material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	if cor.a < 1.0:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if luz_propria:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	else:
		material.emission_enabled = true
		material.emission = cor * 0.25
	var no := MeshInstance3D.new()
	no.mesh = forma
	no.material_override = material
	no.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return no