class_name Joystick
extends Control
## Direcional de toque. Aceita vários dedos: dá para virar e morder ao mesmo tempo.

@export_range(30.0, 200.0, 1.0) var raio: float = 78.0

## x = direita, y = para cima. De -1 a 1.
var valor := Vector2.ZERO

var _dedo := -1


func _input(evento: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if evento is InputEventScreenTouch:
		if evento.pressed and _dedo < 0 and get_global_rect().grow(30.0).has_point(evento.position):
			_dedo = evento.index
			_mover(evento.position)
		elif not evento.pressed and evento.index == _dedo:
			soltar()
	elif evento is InputEventScreenDrag and evento.index == _dedo:
		_mover(evento.position)


func soltar() -> void:
	_dedo = -1
	valor = Vector2.ZERO
	queue_redraw()


func _mover(onde: Vector2) -> void:
	var puxado := ((onde - get_global_rect().get_center()) / raio).limit_length(1.0)
	valor = Vector2(puxado.x, -puxado.y) if puxado.length() > 0.12 else Vector2.ZERO
	queue_redraw()


func _draw() -> void:
	var meio := size * 0.5
	draw_circle(meio, raio, Color(0, 0, 0, 0.25))
	draw_arc(meio, raio, 0.0, TAU, 48, Color(1, 1, 1, 0.6), 3.0, true)
	draw_circle(meio + Vector2(valor.x, -valor.y) * raio * 0.7, raio * 0.42, Color(1, 1, 1, 0.75))
