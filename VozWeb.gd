class_name VozWeb
extends Node
## Microfone e alto-falante do navegador. O botão é do próprio navegador: só assim ele libera o som no celular.
## Mesmo formato do VozDaSala.gd do jogo: 16 kHz, mono, 8 bits (mu-law), pacotes de 40 ms.

signal falou(dados: PackedByteArray)
signal aviso(escrito: String)

var _ao_falar: JavaScriptObject # precisam ficar guardados, senão o navegador perde a ligação
var _ao_avisar: JavaScriptObject

const CODIGO := """
(() => {
	const AMOSTRAS = 640, TAXA = 16000;
	const Contexto = window.AudioContext || window.webkitAudioContext;
	let ctx = null, trilha = null, fonte = null, captura = null, ligada = false, ocupado = false;
	const filas = {};
	const volta = new Float32Array(256);
	for (let i = 0; i < 256; i++) {
		const u = ~i & 255, t = ((((u & 15) << 3) + 132) << ((u >> 4) & 7)) - 132;
		volta[i] = (u & 128 ? -t : t) / 32768;
	}
	const captador = `registerProcessor("voz", class extends AudioWorkletProcessor {
		constructor() { super(); this.fase = 0; this.soma = 0; this.quantos = 0; this.sobra = 0; this.lote = []; }
		process(entradas) {
			const canal = entradas[0][0];
			if (!canal) return true;
			for (const v of canal) {
				this.soma += v; this.quantos++; this.fase += 16000 / sampleRate;
				if (this.fase < 1) continue;
				this.fase -= 1;
				this.lote.push(this.soma / this.quantos);
				this.soma = this.quantos = 0;
				if (this.lote.length === 640) { this.enviar(this.lote); this.lote = []; }
			}
			return true;
		}
		enviar(lote) {
			const pacote = new Uint8Array(640);
			let forca = 0;
			lote.forEach((v, i) => {
				forca += v * v;
				const n = Math.min(Math.abs(v) * 32768 | 0, 32635) + 132;
				let o = 7;
				while (o > 0 && n < (128 << o)) o--;
				pacote[i] = ~((v < 0 ? 128 : 0) | (o << 4) | ((n >> (o + 3)) & 15));
			});
			this.sobra = Math.sqrt(forca / 640) > 0.006 ? 10 : this.sobra - 1;
			if (this.sobra > 0) this.port.postMessage(pacote);
		}
	});`;

	const acordar = () => {
		if (!ctx) ctx = new Contexto();
		if (ctx.state !== "running") ctx.resume();
	};
	for (const e of ["pointerup", "touchend", "click", "keydown"]) window.addEventListener(e, acordar, true);

	const estilo = document.createElement("style");
	estilo.textContent = `#voz { position: fixed; top: 10px; right: 10px; z-index: 9; display: none; height: 46px; padding: 0 16px; font: 17px sans-serif; color: #fff; background: rgba(20, 32, 40, .7); border: 2px solid rgba(255, 255, 255, .45); border-radius: 23px; touch-action: manipulation; -webkit-user-select: none; user-select: none }
		#voz[aria-pressed=true] { background: #1f8a4c; border-color: #fff }
		@media (orientation: portrait) { #voz { top: 112px } }`;
	document.head.appendChild(estilo);
	const botao = document.createElement("button");
	botao.id = "voz";
	botao.type = "button";
	document.body.appendChild(botao);
	const pintar = () => {
		botao.textContent = ligada ? "Microfone ligado" : "Ligar microfone";
		botao.setAttribute("aria-pressed", ligada);
	};
	pintar();

	const desligar = () => {
		if (trilha) trilha.getTracks().forEach(t => t.stop());
		if (fonte) fonte.disconnect();
		if (captura) { captura.port.onmessage = null; captura.disconnect(); }
		trilha = fonte = captura = null;
		ligada = false;
		pintar();
	};
	const ligar = async () => {
		acordar();
		try {
			trilha = await navigator.mediaDevices.getUserMedia({audio: {echoCancellation: true, noiseSuppression: true, autoGainControl: true}});
			if (!ctx.pronto) {
				await ctx.audioWorklet.addModule(URL.createObjectURL(new Blob([captador], {type: "text/javascript"})));
				ctx.pronto = true;
			}
			fonte = ctx.createMediaStreamSource(trilha);
			captura = new AudioWorkletNode(ctx, "voz");
			captura.port.onmessage = e => window.marFalar(btoa(String.fromCharCode(...e.data)));
			fonte.connect(captura);
			captura.connect(ctx.destination); // sai em silêncio: só para o navegador manter ligado
			trilha.getAudioTracks()[0].onended = desligar;
			ligada = true;
			pintar();
		} catch (erro) {
			desligar();
			window.marAvisar(erro.name === "NotAllowedError" ? "O navegador bloqueou o microfone." : erro.name === "NotFoundError" ? "Nenhum microfone encontrado." : "O microfone não abriu.");
		}
	};
	window.marVoz = async () => {
		if (ocupado || botao.style.display !== "block") return;
		ocupado = true;
		if (ligada) desligar(); else await ligar();
		ocupado = false;
	};
	botao.addEventListener("click", () => {
		botao.blur();
		document.querySelector("canvas").focus();
		window.marVoz();
	});
	window.marMostrarVoz = mostrar => {
		botao.style.display = mostrar ? "block" : "none";
		if (!mostrar) desligar();
	};
	window.marTocar = (quem, texto) => {
		if (!ctx || ctx.state !== "running") return;
		const bytes = atob(texto), som = ctx.createBuffer(1, bytes.length, TAXA), canal = som.getChannelData(0);
		for (let i = 0; i < bytes.length; i++) canal[i] = volta[bytes.charCodeAt(i)];
		const agora = ctx.currentTime;
		let quando = filas[quem] || 0;
		if (quando > agora + 0.5) return; // atrasou demais: pula este pedaço
		if (quando < agora + 0.005) quando = agora + 0.08;
		const toca = ctx.createBufferSource();
		toca.buffer = som;
		toca.connect(ctx.destination);
		toca.start(quando);
		filas[quem] = quando + som.duration;
	};
})()
"""


func _ready() -> void:
	if not OS.has_feature("web"):
		return
	_ao_falar = JavaScriptBridge.create_callback(func(valores: Array) -> void: falou.emit(Marshalls.base64_to_raw(str(valores[0]))))
	_ao_avisar = JavaScriptBridge.create_callback(func(valores: Array) -> void: aviso.emit(str(valores[0])))
	var janela := JavaScriptBridge.get_interface("window")
	janela.marFalar = _ao_falar
	janela.marAvisar = _ao_avisar
	JavaScriptBridge.eval(CODIGO, true)


func mostrar(ligar: bool) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.get_interface("window").marMostrarVoz(ligar)


func alternar() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.get_interface("window").marVoz()


func tocar(quem: int, dados: PackedByteArray) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.get_interface("window").marTocar(quem, Marshalls.raw_to_base64(dados))