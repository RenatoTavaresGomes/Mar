class_name SalaWebRTC
extends Node
## Liga dois jogos direto um no outro (WebRTC) a partir de um código de 4 letras.
## Um servidor MQTT público e gratuito só apresenta os dois lados; depois o jogo corre P2P.
## O endereço da sala e as mensagens são cifrados com o código.
## ATENÇÃO: este arquivo existe igual no jogo principal e no cliente Web.

signal aberta(codigo: String) ## Host: a sala está no ar e pode receber gente.
signal falhou(motivo: String)

const SERVIDOR := "wss://broker.emqx.io:8084/mqtt"
const LETRAS := "ABCDEFGHJKLMNPQRSTUVWXYZ" # sem I e O, que se confundem com números
const ESPERA_DA_SALA := 12.0
const ESPERA_DA_CONEXAO := 20.0
const MAIOR_MENSAGEM := 65536

## Descobre o endereço de cada lado. Se tiver um servidor TURN, acrescente aqui nos dois projetos:
## {"urls": ["turn:endereco:3478"], "username": "...", "credential": "..."}
var servidores := [{"urls": ["stun:stun.l.google.com:19302"]}]
var peer: WebRTCMultiplayerPeer
var codigo := ""
var maximo := 4

var _ws: WebSocketPeer
var _ws_aberto := false
var _dados := PackedByteArray()
var _host := false
var _meu_id := 1
var _canal := ""
var _chave := PackedByteArray()
var _cripto := Crypto.new()
var _conexoes := {} # id do outro lado -> {conexao, tempo, respondeu}
var _chamando := -1.0 # cliente: há quanto tempo procura a sala; negativo = não está procurando
var _chamar_em := 0.0
var _batida := 0.0
var _religar := 0.0


static func sortear_codigo() -> String:
	var novo := ""
	for i in 4:
		novo += LETRAS[randi() % LETRAS.length()]
	return novo


static func limpar_codigo(texto: String) -> String:
	var limpo := ""
	for letra in texto.to_upper():
		if LETRAS.contains(letra):
			limpo += letra
	return limpo.left(4)


## Host: abre a sala.
func abrir(com_codigo: String) -> void:
	_meu_id = 1
	_comecar(com_codigo, true)
	peer.create_server()


## Cliente: entra na sala.
func entrar(com_codigo: String) -> void:
	_meu_id = randi_range(2, 2147483646)
	_comecar(com_codigo, false)
	peer.create_client(_meu_id)


func fechar() -> void:
	if _ws != null:
		_ws.close()
	if peer != null:
		peer.close()
	_ws = null
	peer = null
	_religar = 0.0
	_chamando = -1.0
	_conexoes.clear()
	set_process(false)


func _comecar(com_codigo: String, como_host: bool) -> void:
	fechar()
	codigo = com_codigo
	_host = como_host
	_chave = ("mar-rebocador|" + codigo).sha256_buffer()
	for i in 3000: # encarece tentar todos os códigos
		_chave = _resumir(_chave)
	_canal = "mar-rebocador/" + _resumir(_chave).hex_encode().left(24) + "/"
	peer = WebRTCMultiplayerPeer.new()
	peer.peer_connected.connect(_ao_ligar)
	_ligar_servidor()
	set_process(true)


func _resumir(de: PackedByteArray) -> PackedByteArray:
	var conta := HashingContext.new()
	conta.start(HashingContext.HASH_SHA256)
	conta.update(de)
	return conta.finish()


func _ligar_servidor() -> void:
	_ws = WebSocketPeer.new()
	_ws.supported_protocols = PackedStringArray(["mqtt"])
	_ws_aberto = false
	_dados.clear()
	_batida = 0.0
	if _ws.connect_to_url(SERVIDOR) != OK:
		_falhar("Sem acesso à internet.")


func _process(delta: float) -> void:
	if _religar > 0.0:
		_religar -= delta
		if _religar <= 0.0:
			_ligar_servidor()
	if _ws != null:
		_ws.poll()
		match _ws.get_ready_state():
			WebSocketPeer.STATE_OPEN:
				_conversar(delta)
			WebSocketPeer.STATE_CLOSED:
				_ws = null
				if _host: # quem já está jogando não cai: o servidor só serve para entrar
					_religar = 5.0
				elif peer != null and peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
					_falhar("O servidor de salas não respondeu.")
	if _chamando >= 0.0:
		_chamando += delta
		_chamar_em -= delta
		if _chamar_em <= 0.0:
			_chamar_em = 1.5
			_enviar(1, "oi", {})
		if _chamando > ESPERA_DA_SALA:
			_falhar("Sala %s não encontrada." % codigo)
			return
	for id: int in _conexoes.keys():
		var dados: Dictionary = _conexoes[id]
		dados.tempo += delta
		if dados.tempo > ESPERA_DA_CONEXAO:
			_conexoes.erase(id)
			if peer.has_peer(id) and not peer.get_peer(id).connected:
				peer.remove_peer(id)
				if not _host:
					_falhar("Não deu para ligar direto. Tente os dois no mesmo Wi-Fi.")
					return


# --- MQTT 3.1.1, só o necessário ---------------------------------------------

func _conversar(delta: float) -> void:
	if not _ws_aberto:
		_ws_aberto = true
		var corpo := _escrito("MQTT")
		corpo.append_array([4, 2, 0, 30]) # versão, sessão nova, 30 s de tolerância
		corpo.append_array(_escrito("mar" + _cripto.generate_random_bytes(8).hex_encode()))
		_mandar(0x10, corpo)
	_batida += delta
	if _batida > 12.0:
		_batida = 0.0
		_mandar(0xC0, PackedByteArray())
	while _ws != null and _ws.get_available_packet_count() > 0:
		_dados.append_array(_ws.get_packet())
		if _dados.size() > MAIOR_MENSAGEM * 2:
			_dados.clear()
	while _ws != null:
		var tamanho := 0
		var casa := 0
		var i := 1
		while i < _dados.size() and i < 5:
			tamanho |= (_dados[i] & 127) << casa
			casa += 7
			i += 1
			if _dados[i - 1] < 128:
				casa = -1
				break
		if casa != -1 or _dados.size() < i + tamanho:
			return # ainda falta chegar um pedaço
		var tipo := _dados[0] & 0xF0
		var corpo := _dados.slice(i, i + tamanho)
		_dados = _dados.slice(i + tamanho)
		match tipo:
			0x20: # aceito: ouve só o próprio endereço
				if corpo.size() < 2 or corpo[1] != 0:
					_falhar("O servidor de salas recusou a conexão.")
					return
				var pedido := PackedByteArray([0, 1])
				pedido.append_array(_escrito(_canal + str(_meu_id)))
				pedido.append(0)
				_mandar(0x82, pedido)
			0x90: # ouvindo
				if _host:
					aberta.emit(codigo)
				elif _conexoes.is_empty():
					_chamando = 0.0 # chama até o jogo principal responder
					_chamar_em = 0.0
			0x30:
				if corpo.size() > 2:
					_receber(corpo.slice(2 + (corpo[0] << 8 | corpo[1])))


func _escrito(texto: String) -> PackedByteArray:
	var letras := texto.to_utf8_buffer()
	var saida := PackedByteArray([letras.size() >> 8, letras.size() & 255])
	saida.append_array(letras)
	return saida


func _mandar(tipo: int, corpo: PackedByteArray) -> void:
	var saida := PackedByteArray([tipo])
	var resto := corpo.size()
	while true:
		saida.append((resto & 127) | (128 if resto > 127 else 0))
		resto >>= 7
		if resto == 0:
			break
	saida.append_array(corpo)
	_ws.send(saida)


# --- Apresentação dos dois lados --------------------------------------------

func _enviar(para: int, tipo: String, carga: Dictionary) -> void:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	carga.tipo = tipo
	carga.de = _meu_id
	var claro := JSON.stringify(carga).to_utf8_buffer()
	var sobra := 16 - claro.size() % 16
	for i in sobra:
		claro.append(sobra)
	var inicio := _cripto.generate_random_bytes(16)
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_ENCRYPT, _chave, inicio)
	var corpo := _escrito(_canal + str(para))
	corpo.append_array(inicio)
	corpo.append_array(aes.update(claro))
	aes.finish()
	_mandar(0x30, corpo)


func _receber(cifrado: PackedByteArray) -> void:
	if cifrado.size() < 32 or cifrado.size() > MAIOR_MENSAGEM or cifrado.size() % 16 != 0:
		return
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_DECRYPT, _chave, cifrado.slice(0, 16))
	var claro := aes.update(cifrado.slice(16))
	aes.finish()
	var sobra := claro[claro.size() - 1]
	if sobra < 1 or sobra > 16:
		return
	var leitor := JSON.new()
	if leitor.parse(claro.slice(0, claro.size() - sobra).get_string_from_utf8()) != OK or not leitor.data is Dictionary:
		return
	var msg: Dictionary = leitor.data
	var de := int(msg.get("de", 0))
	var sdp := str(msg.get("sdp", ""))
	match str(msg.get("tipo", "")):
		"oi":
			if _host and de > 1:
				_enviar(de, "pode" if peer.get_peers().size() < maximo else "cheia", {})
		"cheia":
			if not _host and _chamando >= 0.0:
				_falhar("A sala está cheia.")
		"pode":
			if not _host and _chamando >= 0.0 and de == 1:
				_chamando = -1.0
				var conexao := _nova_conexao(1)
				if conexao != null:
					conexao.create_offer()
		"offer":
			if not _host or de < 2 or _conexoes.has(de) or peer.has_peer(de) or _conexoes.size() >= maximo * 2 or peer.get_peers().size() >= maximo:
				return
			var conexao := _nova_conexao(de)
			if conexao != null:
				conexao.set_remote_description("offer", sdp)
		"answer":
			if not _host and _conexoes.has(de) and not _conexoes[de].respondeu:
				_conexoes[de].respondeu = true
				_conexoes[de].conexao.set_remote_description("answer", sdp)
		"candidato":
			if _conexoes.has(de):
				_conexoes[de].conexao.add_ice_candidate(str(msg.get("mid", "")), int(msg.get("linha", 0)), sdp)


func _nova_conexao(id: int) -> WebRTCPeerConnection:
	var conexao := WebRTCPeerConnection.new()
	if conexao.initialize({"iceServers": servidores}) != OK:
		_falhar("Falta o plugin WebRTC (addons/webrtc_native).")
		return null
	conexao.session_description_created.connect(func(tipo: String, sdp: String) -> void:
		if _conexoes.has(id):
			(_conexoes[id].conexao as WebRTCPeerConnection).set_local_description(tipo, sdp)
			_enviar(id, tipo, {"sdp": sdp}))
	conexao.ice_candidate_created.connect(func(mid: String, linha: int, sdp: String) -> void:
		_enviar(id, "candidato", {"mid": mid, "linha": linha, "sdp": sdp}))
	_conexoes[id] = {"conexao": conexao, "tempo": 0.0, "respondeu": false}
	if peer.add_peer(conexao, id) != OK:
		_conexoes.erase(id)
		return null
	return conexao


func _ao_ligar(id: int) -> void:
	_conexoes.erase(id)
	if not _host and _ws != null: # já está P2P: o servidor não é mais preciso
		_ws.close()


func _falhar(motivo: String) -> void:
	fechar()
	falhou.emit(motivo)


func _exit_tree() -> void:
	fechar()
