extends Node3D
## Cliente Web: entra na sala do jogo principal e comanda o barco ou um tubarão.
## A embarcação é a que estiver em uso no jogo principal.
## Celular: direcional e botões na tela. PC: WASD ou setas, Espaço morde, E sobe, Q desce,
## 1 e 2 trocam, 3 vê o jogador do VR de perto, V liga o microfone.
## O link pode levar o código: https://usuario.github.io/repositorio/?sala=ABCD

enum Papel { NENHUM, REBOCADOR, TUBARAO }
enum Bicho { RONDA, PREPARO, INVESTIDA, MORDIDA, MERGULHO, FUGA, MORTO, RESERVA } # igual ao Shark.Estado

const ENVIOS_POR_SEGUNDO := 20.0
const TUBAROES := 6
const SEM_NOTICIA := 8.0
const DORSO_FORA := 0.35 # aqui o mar é liso: os tubarões nadam um pouco mais altos para serem vistos

@export var cor_do_dia: Color = Color(0.68, 0.82, 0.88)
@export var cor_da_noite: Color = Color(0.04, 0.07, 0.15)

var _sala := SalaWebRTC.new()
var _papel := Papel.NENHUM
var _meu_tubarao := -1
var _pode_morder := false
var _mordidas := 0
var _jogando := false
var _silencio := 0.0
var _relogio := 0.0
var _claridade := 1.0
var _fase := 0.0
var _giro_camera := 0.0
var _recem := true
var _barco := {} # alvo mais novo de cada coisa: {pos, giro, vel, idade}
var _bichos: Array[Dictionary] = []
var _malhas: Array[Node3D] = []
var _materiais: Array[ShaderMaterial] = []
var _baleia := {}
var _aviso_ate := 0.0
var _bordo := Bordo.new()
var _de_perto := true # câmera junto do jogador do VR
var _casco: StandardMaterial3D
var _embarcacao := 0 # 0 = rebocador, 1 = barco de mergulho, 2 = canoa: igual ao Boat.embarcacao
var _malhas_do_barco: Array[Array] = [[], [], []]
var _voz := VozWeb.new()
var _fundo_do_mar := 0.0 # 0 = câmera na superfície, 1 = debaixo da água
var _ao_enviar: JavaScriptObject # precisa ficar guardado, senão o navegador perde a ligação

# Campo de texto de verdade do navegador: é ele que abre o teclado do celular.
const FORMULARIO := """
(() => {
	const f = document.createElement("form");
	f.autocomplete = "off";
	f.style.cssText = "position:fixed;inset:0;margin:auto;width:min(84vw,340px);height:max-content;box-sizing:border-box;padding:20px;display:flex;flex-direction:column;gap:14px;background:rgba(8,26,38,.88);border-radius:14px;font-family:sans-serif;color:#fff;text-align:center;z-index:10";
	f.innerHTML = `<label for="codigo" style="font-size:22px">Código da sala</label>
		<input id="codigo" type="text" maxlength="4" placeholder="ABCD" autocapitalize="characters" autocorrect="off" spellcheck="false" enterkeyhint="go" style="width:100%;box-sizing:border-box;padding:12px;font-size:34px;text-align:center;letter-spacing:8px;text-transform:uppercase;border:2px solid #7fb4c9;border-radius:10px;background:#fff;color:#08202e">
		<button type="submit" style="padding:15px;font-size:22px;border:0;border-radius:10px;background:#e0a030;color:#1a1200">Entrar</button>
		<div id="motivo" role="status" style="min-height:22px;font-size:17px"></div>`;
	document.body.appendChild(f);
	const campo = f.querySelector("input"), botao = f.querySelector("button"), motivo = f.querySelector("#motivo");
	f.addEventListener("submit", e => {
		e.preventDefault();
		campo.blur();
		window.marEntrar(campo.value);
	});
	window.marFormulario = (mostrar, texto, ocupado, codigo) => {
		f.style.display = mostrar ? "flex" : "none";
		motivo.textContent = texto;
		botao.disabled = ocupado;
		botao.style.opacity = ocupado ? .5 : 1;
		if (codigo) campo.value = codigo;
		if (!mostrar) { campo.blur(); document.querySelector("canvas").focus(); }
	};
})()
"""

@onready var _camera: Camera3D = $Camera3D
@onready var _mar: MeshInstance3D = $Mar
@onready var _rebocador: Node3D = $Rebocador
@onready var _corpo_da_baleia: Node3D = $Baleia
@onready var _luz: DirectionalLight3D = $Luz
@onready var _ambiente: Environment = ($Ambiente as WorldEnvironment).environment
@onready var _inicio: Control = $UI/Inicio
@onready var _codigo: LineEdit = $UI/Inicio/Caixa/Linhas/Codigo
@onready var _conectar: Button = $UI/Inicio/Caixa/Linhas/Conectar
@onready var _motivo: Label = $UI/Inicio/Caixa/Linhas/Motivo
@onready var _jogo: Control = $UI/Jogo
@onready var _quer_barco: Button = $UI/Jogo/Papeis/Rebocador
@onready var _quer_tubarao: Button = $UI/Jogo/Papeis/Tubarao
@onready var _ver_vr: Button = $UI/Jogo/Papeis/VerVR
@onready var _placar: Label = $UI/Jogo/Placar
@onready var _dica: Label = $UI/Jogo/Dica
@onready var _joystick: Joystick = $UI/Jogo/Joystick
@onready var _canto: Control = $UI/Jogo/CantoMorder
@onready var _morder: TouchScreenButton = $UI/Jogo/CantoMorder/Morder
@onready var _subir: TouchScreenButton = $UI/Jogo/CantoMorder/Subir
@onready var _descer: TouchScreenButton = $UI/Jogo/CantoMorder/Descer


func _ready() -> void:
	# A rede é só deste nó, como no NetworkManager.gd: por isso os dois se entendem.
	get_tree().set_multiplayer(MultiplayerAPI.create_default_interface(), get_path())
	multiplayer.connected_to_server.connect(_ao_conectar)
	multiplayer.server_disconnected.connect(_cair.bind("O jogo principal saiu."))
	multiplayer.connection_failed.connect(_cair.bind("Não deu para conectar."))
	_sala.falhou.connect(_cair)
	add_child(_sala)
	_criar_tubaroes()
	_pintar_de_vertices(_rebocador)
	_criar_outro(1, preload("res://mergulho.glb"))
	_criar_outro(2, preload("res://canoa.glb"))
	_bordo.tubaroes = _malhas
	_rebocador.add_child(_bordo)
	_bordo.visible = false
	_conectar.pressed.connect(_entrar)
	_codigo.text_submitted.connect(func(_t: String) -> void: _entrar())
	_codigo.text_changed.connect(_ao_digitar)
	_quer_barco.pressed.connect(_escolher.bind(Papel.REBOCADOR))
	_quer_tubarao.pressed.connect(_escolher.bind(Papel.TUBARAO))
	_ver_vr.toggled.connect(_olhar_de_perto)
	_morder.pressed.connect(_apertar_morder)
	_voz.falou.connect(_ao_falar)
	_voz.aviso.connect(receber_aviso)
	add_child(_voz)
	get_window().size_changed.connect(_ajustar_tela)
	_ajustar_tela()
	_criar_formulario()
	_mostrar_inicio("")
	var sala := _sala_do_link()
	if sala != "":
		_codigo.text = sala
		_entrar()


# --- Sala -------------------------------------------------------------------

func _entrar() -> void:
	var codigo := SalaWebRTC.limpar_codigo(_codigo.text)
	if codigo.length() != 4:
		_dizer("O código tem 4 letras.")
		return
	_codigo.text = codigo
	_codigo.release_focus()
	_conectar.disabled = true
	_dizer("Procurando a sala %s..." % codigo)
	_sala.entrar(codigo)
	multiplayer.multiplayer_peer = _sala.peer


func _ao_conectar() -> void:
	_jogando = true
	_recem = true
	_silencio = 0.0
	_inicio.visible = false
	_formulario(false, "")
	_jogo.visible = true
	_bordo.visible = true
	_voz.mostrar(true)
	_mudar_papel(Papel.NENHUM)


func _cair(motivo: String) -> void:
	_jogando = false
	multiplayer.multiplayer_peer = null
	_sala.fechar()
	_mostrar_inicio(motivo)


func _mostrar_inicio(motivo: String) -> void:
	_inicio.visible = not OS.has_feature("web")
	_jogo.visible = false
	_bordo.visible = false
	_voz.mostrar(false)
	_conectar.disabled = false
	_dizer(motivo)
	_joystick.soltar()


func _sala_do_link() -> String:
	if not OS.has_feature("web"):
		return ""
	var sala := SalaWebRTC.limpar_codigo(str(JavaScriptBridge.eval("new URLSearchParams(location.search).get('sala') || ''")))
	return sala if sala.length() == 4 else ""


func _dizer(texto: String) -> void:
	_motivo.text = texto
	_formulario(true, texto)


func _criar_formulario() -> void:
	if not OS.has_feature("web"):
		return
	_ao_enviar = JavaScriptBridge.create_callback(_receber_codigo)
	JavaScriptBridge.get_interface("window").marEntrar = _ao_enviar
	JavaScriptBridge.eval(FORMULARIO, true)


func _formulario(mostrar: bool, texto: String) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.get_interface("window").marFormulario(mostrar, texto, _conectar.disabled, _codigo.text)


func _receber_codigo(valores: Array) -> void:
	if _jogando or _conectar.disabled:
		return
	_codigo.text = str(valores[0])
	_entrar()


# Com o celular em pé, a tela é medida pela largura menor: os botões não encolhem.
func _ajustar_tela() -> void:
	var janela := get_window()
	janela.content_scale_size = Vector2i(480, 800) if janela.size.y > janela.size.x else Vector2i(800, 480)

func _ao_digitar(texto: String) -> void:
	var limpo := SalaWebRTC.limpar_codigo(texto)
	if limpo != texto:
		_codigo.text = limpo
		_codigo.caret_column = limpo.length()


# --- Comandos ---------------------------------------------------------------

func _unhandled_key_input(evento: InputEvent) -> void:
	if not _jogando or not evento.pressed or evento.is_echo():
		return
	match (evento as InputEventKey).physical_keycode:
		KEY_1: _escolher(Papel.REBOCADOR)
		KEY_2: _escolher(Papel.TUBARAO)
		KEY_3: _olhar_de_perto(not _de_perto)
		KEY_V: _voz.alternar()
		KEY_SPACE: _apertar_morder()


func _escolher(papel: Papel) -> void:
	_quer_barco.release_focus()
	_quer_tubarao.release_focus()
	escolher_papel.rpc_id(1, papel)


func _olhar_de_perto(ligar: bool) -> void:
	_de_perto = ligar
	_recem = true
	_ver_vr.set_pressed_no_signal(ligar)


func _apertar_morder() -> void:
	if _papel == Papel.TUBARAO:
		_mordidas += 1
		Input.vibrate_handheld(40)


func _movimento() -> Vector3:
	var teclas := Vector2(
			_tecla(KEY_D, KEY_RIGHT) - _tecla(KEY_A, KEY_LEFT),
			_tecla(KEY_W, KEY_UP) - _tecla(KEY_S, KEY_DOWN))
	var plano := (teclas + _joystick.valor).clampf(-1.0, 1.0)
	var sobe := 0.0
	if _papel == Papel.TUBARAO:
		sobe = _tecla(KEY_E, KEY_PAGEUP) - _tecla(KEY_Q, KEY_PAGEDOWN) + float(_subir.is_pressed()) - float(_descer.is_pressed())
	return Vector3(plano.x, plano.y, clampf(sobe, -1.0, 1.0))


func _ao_falar(dados: PackedByteArray) -> void:
	if _jogando:
		falar.rpc_id(1, dados)


func _tecla(a: Key, b: Key) -> float:
	return float(Input.is_physical_key_pressed(a) or Input.is_physical_key_pressed(b))


# Estes têm de existir com o mesmo nome e a mesma marcação do NetworkManager.gd.

@rpc("any_peer", "unreliable")
func enviar_comando(_movimento_pedido: Vector3, _total_de_mordidas: int) -> void:
	pass


@rpc("any_peer", "unreliable_ordered")
func falar(_dados: PackedByteArray) -> void:
	pass


@rpc("authority", "unreliable_ordered")
func ouvir(quem: int, dados: PackedByteArray) -> void:
	_voz.tocar(quem, dados)


@rpc("any_peer", "reliable")
func escolher_papel(_novo: int) -> void:
	pass


@rpc("authority", "unreliable")
func receber_estado(d: PackedFloat32Array, eu: PackedInt32Array) -> void:
	if d.size() < 17 or eu.size() < 3:
		return
	_silencio = 0.0
	if eu[0] != _papel:
		_mudar_papel(eu[0] as Papel)
	if eu[1] != _meu_tubarao:
		_meu_tubarao = eu[1]
		_recem = true
	_pode_morder = eu[2] == 1
	_guardar(_barco, Vector3(d[0], 0.0, d[1]), Vector3(d[2], d[3], d[4]))
	_barco.vel = Vector3(d[5], 0.0, d[6])
	_claridade = d[7]
	_placar.text = "Nível %d    Tubarões %d    Pontos %d    Casco %d%%" % [maxi(int(d[8]), 1), int(d[9]), int(d[10]), roundi(d[11])]
	_corpo_da_baleia.visible = d[12] > 0.5
	_guardar(_baleia, Vector3(d[13], d[14], d[15]), Vector3(0.0, d[16], 0.0))
	for bicho in _bichos:
		bicho.vivo = false
	_bordo.comecar_pacote()
	var embarcacao := 0
	for i in range(17, d.size() - 7, 8):
		var qual := int(d[i])
		if qual == Bordo.Item.EMBARCACAO:
			embarcacao = int(d[i + 1])
		elif qual >= Bordo.Item.CABECA:
			_bordo.receber(qual, int(d[i + 1]), Vector3(d[i + 2], d[i + 3], d[i + 4]), Vector3(d[i + 5], d[i + 6], d[i + 7]))
		if qual < 0 or qual >= TUBAROES:
			continue
		var bicho := _bichos[qual]
		bicho.vivo = true
		bicho.estado = int(d[i + 1])
		_guardar(bicho, Vector3(d[i + 2], d[i + 3] + DORSO_FORA, d[i + 4]), Vector3(d[i + 5], d[i + 6], d[i + 7]))
	_bordo.terminar_pacote()
	if embarcacao != _embarcacao:
		_trocar_embarcacao(embarcacao)


@rpc("authority", "reliable")
func receber_aviso(escrito: String) -> void:
	_dica.text = escrito
	_aviso_ate = 3.0


func _mudar_papel(papel: Papel) -> void:
	_papel = papel
	_olhar_de_perto(papel == Papel.NENHUM)
	_joystick.visible = papel != Papel.NENHUM
	_canto.visible = papel == Papel.TUBARAO
	_joystick.soltar()
	_quer_barco.set_pressed_no_signal(papel == Papel.REBOCADOR)
	_quer_tubarao.set_pressed_no_signal(papel == Papel.TUBARAO)


# --- Desenho ----------------------------------------------------------------

func _process(delta: float) -> void:
	_fase += delta * 7.0
	if not _jogando:
		_camera.look_at_from_position(Vector3(sin(_fase * 0.01), 0.35, cos(_fase * 0.01)) * 55.0, Vector3(0.0, 5.0, 0.0))
		_pintar_o_dia()
		return
	_silencio += delta
	if _silencio > SEM_NOTICIA:
		_cair("A conexão caiu.")
		return
	_relogio += delta
	if _relogio >= 1.0 / ENVIOS_POR_SEGUNDO:
		_relogio = 0.0
		enviar_comando.rpc_id(1, _movimento(), _mordidas)
	if _barco.is_empty():
		return
	_acompanhar(_rebocador, _barco, delta)
	if _corpo_da_baleia.visible:
		_acompanhar(_corpo_da_baleia, _baleia, delta)
	for i in TUBAROES:
		var vivo: bool = _bichos[i].get("vivo", false)
		if vivo and not _malhas[i].visible:
			_malhas[i].position = _bichos[i].pos
		_materiais[i].set_shader_parameter(&"luz", _claridade)
		_malhas[i].visible = vivo
		if vivo:
			_acompanhar(_malhas[i], _bichos[i], delta)
			_materiais[i].set_shader_parameter(&"fase", _fase * (1.6 if _bichos[i].estado == Bicho.INVESTIDA else 1.0) + i * 1.7)
	_mover_camera(delta)
	_pintar_o_dia()
	_escrever_dica(delta)


# Guarda o que chegou e a velocidade, para continuar o movimento entre um pacote e outro.
func _guardar(alvo: Dictionary, pos: Vector3, giro: Vector3) -> void:
	var idade: float = alvo.get("idade", 1.0)
	var antes: Vector3 = alvo.get("pos", pos)
	var nova := (pos - antes) / maxf(idade, 1.0 / ENVIOS_POR_SEGUNDO)
	alvo.vel = (alvo.get("vel", Vector3.ZERO) as Vector3).lerp(nova, 0.35) if nova.length() < 60.0 else Vector3.ZERO
	alvo.pos = pos
	alvo.giro = giro
	alvo.idade = 0.0


func _acompanhar(no: Node3D, alvo: Dictionary, delta: float) -> void:
	alvo.idade += delta
	var previsto: Vector3 = alvo.pos + alvo.vel * minf(alvo.idade, 0.3)
	var peso := 1.0 - exp(-12.0 * delta)
	no.position = no.position.lerp(previsto, peso) if no.position.distance_to(previsto) < 40.0 else previsto
	no.quaternion = no.quaternion.slerp(Quaternion.from_euler(alvo.giro), peso)


func _mover_camera(delta: float) -> void:
	var quem := _rebocador
	var recuo := Vector3(0.0, 24.0, 52.0)
	var mira := Vector3(0.0, 4.0, -14.0)
	if _embarcacao > 0: # menores: câmera mais perto
		var perto_dele: float = [1.0, 0.68, 0.45][_embarcacao]
		recuo *= perto_dele
		mira *= perto_dele
	if _papel == Papel.TUBARAO and _meu_tubarao >= 0 and _malhas[_meu_tubarao].visible:
		quem = _malhas[_meu_tubarao]
		recuo = Vector3(0.0, 4.2, 10.0)
		mira = Vector3(0.0, 1.2, -8.0)
	var perto := _de_perto and _bordo.tem_jogador()
	_bordo.largura_do_risco = 0.05 if perto else 0.3
	# De perto, o barco some entre a câmera e o jogador: dá para ver dentro da cabine.
	for lista in _malhas_do_barco:
		for malha: MeshInstance3D in lista:
			(malha.material_override as StandardMaterial3D).distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER if perto else BaseMaterial3D.DISTANCE_FADE_DISABLED
	if perto:
		quem = _bordo.cabeca()
		recuo = Vector3(1.2, 1.1, 3.6)
		mira = Vector3(0.0, -0.3, -6.0)
	var frente := -quem.global_basis.z
	var giro := atan2(-frente.x, -frente.z)
	_giro_camera = giro if _recem else lerp_angle(_giro_camera, giro, 1.0 - exp(-3.5 * delta))
	var base := Basis(Vector3.UP, _giro_camera)
	var centro := quem.global_position * Vector3(1, float(perto), 1)
	if quem != _rebocador and not perto: # desce junto com o tubarão
		centro.y = minf(quem.global_position.y + 1.0, 0.0)
	if get_viewport().get_visible_rect().size.aspect() < 1.0: # celular em pé: mais longe, para caber
		recuo *= Vector3(0.45, 1.35, 1.35)
	_camera.look_at_from_position(centro + base * recuo, centro + base * mira)
	_recem = false
	_mar.global_position = Vector3(_camera.global_position.x, 0.0, _camera.global_position.z)
	_fundo_do_mar = 1.0 - smoothstep(-0.6, 0.4, _camera.global_position.y)
	($Mar/Fundo as Node3D).position.y = -9.0 if centro.y > -0.5 else -30.0
	($Mar/Fundo as Node3D).visible = _camera.global_position.y > 0.0


func _pintar_o_dia() -> void:
	var ceu := cor_da_noite.lerp(cor_do_dia, _claridade).lerp(Color(0.02, 0.24, 0.34) * lerpf(0.3, 1.0, _claridade), _fundo_do_mar)
	_ambiente.fog_enabled = _fundo_do_mar > 0.0
	_ambiente.fog_light_color = ceu
	_ambiente.fog_density = 0.022 * _fundo_do_mar
	_ambiente.background_color = ceu
	_ambiente.ambient_light_color = ceu.lerp(Color.WHITE, 0.4)
	_ambiente.ambient_light_energy = lerpf(0.45, 0.6, _claridade)
	_luz.light_energy = lerpf(0.25, 1.1, _claridade)
	var agua := _mar.material_override as ShaderMaterial
	agua.set_shader_parameter(&"luz", lerpf(0.3, 1.0, _claridade))
	agua.set_shader_parameter(&"horizonte", ceu)
	(($Mar/Fundo as MeshInstance3D).mesh.surface_get_material(0) as StandardMaterial3D).albedo_color = Color(0.005, 0.13, 0.22) * lerpf(0.3, 1.0, _claridade)


func _escrever_dica(delta: float) -> void:
	_aviso_ate -= delta
	if _aviso_ate > 0.0:
		return
	_morder.modulate = Color(1.0, 0.35, 0.3) if _pode_morder else Color(1, 1, 1, 0.6)
	match _papel:
		Papel.NENHUM:
			_dica.text = "Escolha: %s ou Tubarão" % _quer_barco.text
		Papel.REBOCADOR:
			_dica.text = ""
		Papel.TUBARAO:
			if _meu_tubarao < 0 or not _malhas[_meu_tubarao].visible:
				_dica.text = "Esperando um tubarão livre..."
			elif _bichos[_meu_tubarao].estado == Bicho.MORTO:
				_dica.text = "Você foi arpoado!"
			elif _bichos[_meu_tubarao].estado == Bicho.FUGA:
				_dica.text = "Ferido! Fugindo..."
			elif _bichos[_meu_tubarao].estado == Bicho.RONDA:
				var eu := _malhas[_meu_tubarao]
				var ate := (_rebocador.global_position - eu.global_position) * Vector3(1, 0, 1)
				var lado := (eu.global_basis.inverse() * ate)
				var onde := "à frente" if absf(atan2(lado.x, -lado.z)) < 0.4 else ("à direita" if lado.x > 0.0 else "à esquerda")
				_dica.text = "MORDA!" if _pode_morder else "Barco %s, %d m" % [onde, roundi(ate.length())]
				var fundo := -eu.global_position.y - 1.5
				if fundo > 2.0:
					_dica.text += "  |  Fundo %d m" % roundi(fundo)
			else:
				_dica.text = ""


func _criar_tubaroes() -> void:
	var modelo: PackedScene = preload("res://tubarao.glb")
	for i in TUBAROES:
		var novo := modelo.instantiate() as Node3D
		var material := ShaderMaterial.new()
		material.shader = preload("res://tubarao_web.gdshader")
		for malha: MeshInstance3D in novo.find_children("*", "MeshInstance3D", true, false):
			malha.material_override = material
			malha.extra_cull_margin = 1.0
		novo.visible = false
		add_child(novo)
		_malhas.append(novo)
		_materiais.append(material)
		_bichos.append({"vivo": false, "estado": Bicho.RONDA})


# Mesmo lugar do rebocador; fica escondido até o jogo principal trocar.
func _criar_outro(qual: int, cena: PackedScene) -> void:
	var modelo := cena.instantiate() as Node3D
	for malha: MeshInstance3D in modelo.find_children("*", "MeshInstance3D", true, false):
		var material := _casco.duplicate() as StandardMaterial3D
		material.vertex_color_use_as_albedo = false
		material.albedo_texture = (malha.mesh.surface_get_material(0) as BaseMaterial3D).albedo_texture
		malha.material_override = material
		malha.visible = false
		_malhas_do_barco[qual].append(malha)
	_rebocador.add_child(modelo)


func _trocar_embarcacao(qual: int) -> void:
	_embarcacao = clampi(qual, 0, _malhas_do_barco.size() - 1)
	_recem = true
	for i in _malhas_do_barco.size():
		for malha: MeshInstance3D in _malhas_do_barco[i]:
			malha.visible = i == _embarcacao
	_quer_barco.text = ["Rebocador", "Barco", "Canoa"][_embarcacao]


func _pintar_de_vertices(no: Node3D) -> void:
	var material := StandardMaterial3D.new()
	_casco = material
	material.distance_fade_min_distance = 3.5
	material.distance_fade_max_distance = 4.1
	material.vertex_color_use_as_albedo = true
	material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	material.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	for malha: MeshInstance3D in no.find_children("*", "MeshInstance3D", true, false):
		malha.material_override = material
		_malhas_do_barco[0].append(malha)
