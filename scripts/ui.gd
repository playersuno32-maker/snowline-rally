extends CanvasLayer
## Mobile landscape HUD. Owns input intentions and presentation only.
## Physics/gear interlock belong to vehicle; telemetry is read-only here.

const LEFT := "left"
const RIGHT := "right"
const GAS := "gas"
const BRAKE := "brake"
const HANDBRAKE := "handbrake"
const REVERSE := "reverse"

const INK := Color(0.91, 0.95, 0.98, 1.0)
const MUTED := Color(0.69, 0.77, 0.83, 1.0)
const PANEL := Color(0.055, 0.085, 0.115, 0.88)
const EDGE := Color(0.32, 0.41, 0.47, 0.76)
const ICE := Color(0.49, 0.79, 0.90, 1.0)
const AMBER := Color(0.97, 0.70, 0.38, 1.0)
const RED := Color(0.95, 0.54, 0.47, 1.0)

class HUDCanvas extends Control:
	var controller: CanvasLayer
	func _draw() -> void:
		if is_instance_valid(controller):
			controller._draw_hud(self)

var _canvas: HUDCanvas
var _rects: Dictionary = {}
var _touches: Dictionary = {}
var _keys: Dictionary = {}
var _reverse_requested := false
var _telemetry_speed := 0.0
var _telemetry_reverse := false
var _telemetry_surface := ""
var _styles: Dictionary = {}
var _layout_size := Vector2.ZERO

func _ready() -> void:
	layer = 20
	_canvas = HUDCanvas.new()
	_canvas.name = "DriveHUD"
	_canvas.controller = self
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_viewport().size_changed.connect(_resize_hud)
	_resize_hud()

## All fields are input intentions. A reverse request never originates
## from the brake control, and steering is on [-1,+1].
func sample_input() -> Dictionary:
	var left := _is_active(LEFT) or _key(KEY_A) or _key(KEY_LEFT)
	var right := _is_active(RIGHT) or _key(KEY_D) or _key(KEY_RIGHT)
	return {
		"throttle": float(_is_active(GAS) or _key(KEY_W) or _key(KEY_UP)),
		"brake": float(_is_active(BRAKE) or _key(KEY_S) or _key(KEY_DOWN)),
		"steering": float(right) - float(left),
		"handbrake": _is_active(HANDBRAKE) or _key(KEY_SPACE),
		"reverse": _reverse_requested
	}

func update_telemetry(speed_kmh: float, is_reverse: bool, surface_name: String = "") -> void:
	if not is_finite(speed_kmh):
		speed_kmh = 0.0
	var speed := absf(speed_kmh)
	if roundi(speed) != roundi(_telemetry_speed) or is_reverse != _telemetry_reverse or (speed <= 1.6) != (_telemetry_speed <= 1.6) or surface_name != _telemetry_surface:
		_telemetry_speed = speed
		_telemetry_reverse = is_reverse
		_telemetry_surface = surface_name
		_redraw()
	else:
		_telemetry_speed = speed

## Explicit reset clears all held controls and requested direction.
func clear_input() -> void:
	_touches.clear()
	_keys.clear()
	_reverse_requested = false
	_redraw()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		# Do not shift the vehicle on focus loss: retain its last actual gear.
		_touches.clear()
		_keys.clear()
		_reverse_requested = _telemetry_reverse
		_redraw()

func _resize_hud() -> void:
	if not is_instance_valid(_canvas):
		return
	var s := get_viewport().get_visible_rect().size
	if s == _layout_size:
		return
	_layout_size = s
	# Existing fingers must be pressed again after a resize/rotation so no
	# control can remain active after its hit region moved.
	_touches.clear()
	_layout_buttons(s)
	_redraw()

func _layout_buttons(s: Vector2) -> void:
	_rects.clear()
	var scale := clampf(s.y / 720.0, 0.62, 1.20)
	var margin := 26.0 * scale
	var gap := 12.0 * scale
	var steer_w := 112.0 * scale
	var steer_h := 112.0 * scale
	var pedal_w := 116.0 * scale
	var pedal_h := 126.0 * scale
	var upper_h := 80.0 * scale
	# Narrow portrait layouts are not the target of this landscape slice,
	# but still prevent overlap if a phone is briefly rotated.
	var needed := (2.0 * steer_w + 2.0 * pedal_w + 5.0 * gap + 2.0 * margin)
	if s.x < needed:
		var shrink := clampf(s.x / needed, 0.35, 1.0)
		margin *= shrink; gap *= shrink
		steer_w *= shrink; steer_h *= shrink
		pedal_w *= shrink; pedal_h *= shrink; upper_h *= shrink
	var y_steer := s.y - margin - steer_h
	var y_pedal := s.y - margin - pedal_h
	var x_gas := s.x - margin - pedal_w
	var x_brake := x_gas - pedal_w - gap
	_rects[LEFT] = Rect2(Vector2(margin, y_steer), Vector2(steer_w, steer_h))
	_rects[RIGHT] = Rect2(Vector2(margin + steer_w + gap, y_steer), Vector2(steer_w, steer_h))
	_rects[GAS] = Rect2(Vector2(x_gas, y_pedal), Vector2(pedal_w, pedal_h))
	_rects[BRAKE] = Rect2(Vector2(x_brake, y_pedal), Vector2(pedal_w, pedal_h))
	_rects[HANDBRAKE] = Rect2(Vector2(x_brake, y_pedal - gap - upper_h), Vector2(pedal_w, upper_h))
	_rects[REVERSE] = Rect2(Vector2(x_gas, y_pedal - gap - upper_h), Vector2(pedal_w, upper_h))

func _key(code: Key) -> bool:
	return _keys.has(code)

func _is_active(action: String) -> bool:
	for t in _touches.values():
		if t.action == action:
			return true
	return false

func _target_at(point: Vector2) -> String:
	for action in _rects:
		if (_rects[action] as Rect2).has_point(point):
			return action
	return ""

func _family(action: String) -> String:
	if action in [LEFT, RIGHT]:
		return "steer"
	if action in [GAS, BRAKE]:
		return "pedal"
	return action

func _toggle_reverse() -> void:
	# Only an intentional selector press while essentially stationary
	# issues a new direction request. The vehicle has its own interlock.
	if _telemetry_speed <= 1.6:
		_reverse_requested = not _reverse_requested

func _touch_start(index: int, point: Vector2) -> bool:
	var action := _target_at(point)
	if action.is_empty():
		return false
	_touches[index] = {"family": _family(action), "action": action}
	if action == REVERSE:
		_toggle_reverse()
	_redraw()
	return true

func _touch_move(index: int, point: Vector2) -> bool:
	if not _touches.has(index):
		return false
	var t: Dictionary = _touches[index]
	var action := _target_at(point)
	# Sliding between paired arrows/pedals is deliberate and safe. Sliding
	# across unrelated groups cannot change gear or activate another action.
	if t.family == REVERSE:
		return true
	var next := action if _family(action) == t.family else ""
	if t.action != next:
		t.action = next
		_touches[index] = t
		_redraw()
	return true

func _touch_end(index: int) -> bool:
	if not _touches.has(index):
		return false
	_touches.erase(index)
	_redraw()
	return true

func _input(event: InputEvent) -> void:
	var consumed := false
	if event is InputEventScreenTouch:
		if event.canceled or not event.pressed:
			consumed = _touch_end(event.index)
		else:
			consumed = _touch_start(event.index, event.position)
	elif event is InputEventScreenDrag:
		consumed = _touch_move(event.index, event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.device != InputEvent.DEVICE_ID_EMULATION:
		# Desktop clicks are useful for testing the same geometry. Emulated
		# mouse events from a real touch are ignored, never counted twice.
		consumed = _touch_start(-1, event.position) if event.pressed else _touch_end(-1)
	elif event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
		consumed = _touch_move(-1, event.position)
	elif event is InputEventKey:
		var code:Key = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
		if code in [KEY_W,KEY_A,KEY_S,KEY_D,KEY_UP,KEY_DOWN,KEY_LEFT,KEY_RIGHT,KEY_SPACE,KEY_V]:
			if event.pressed:
				if code == KEY_V and not event.echo and not _keys.has(code):
					_toggle_reverse()
				_keys[code] = true
			else:
				_keys.erase(code)
			consumed = true
			_redraw()
	if consumed:
		get_viewport().set_input_as_handled()

func _redraw() -> void:
	if is_instance_valid(_canvas):
		_canvas.queue_redraw()

func _box(color: Color, border: Color, radius: int, width: int = 2) -> StyleBoxFlat:
	var key := [color, border, radius, width]
	if _styles.has(key):
		return _styles[key]
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.border_color = border
	sb.set_border_width_all(width)
	sb.set_corner_radius_all(radius)
	sb.anti_aliasing = true
	_styles[key] = sb
	return sb

func _text(c: Control, value: String, center: Vector2, size: int, color: Color) -> void:
	var f := ThemeDB.fallback_font
	var extent := f.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
	var baseline := center.y + (f.get_ascent(size)-f.get_descent(size)) * 0.5
	c.draw_string(f, Vector2(center.x - extent.x * 0.5, baseline), value, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)

func _draw_hud(c: Control) -> void:
	if _layout_size == Vector2.ZERO:
		return
	var s := _layout_size
	var scale := clampf(s.y / 720.0, 0.62, 1.20)
	var margin := 26.0 * scale
	# Small speed/gear readout, separate from steering and pedals.
	var hud := Rect2(Vector2(margin, margin), Vector2(202.0, 92.0) * scale)
	c.draw_style_box(_box(PANEL, EDGE, roundi(16.0 * scale)), hud)
	var speed_text := str(roundi(_telemetry_speed))
	_text(c, speed_text, hud.position + Vector2(65.0, 37.0) * scale, roundi(44.0 * scale), INK)
	_text(c, "км/ч", hud.position + Vector2(65.0, 72.0) * scale, roundi(17.0 * scale), MUTED)
	c.draw_line(hud.position + Vector2(119.0, 15.0) * scale, hud.position + Vector2(119.0, 77.0) * scale, EDGE, maxf(1.0, 1.0 * scale), true)
	var gear_color := AMBER if _telemetry_reverse else ICE
	_text(c, "R" if _telemetry_reverse else "D", hud.position + Vector2(160.0, 42.0) * scale, roundi(36.0 * scale), gear_color)
	_text(c, "ХОД", hud.position + Vector2(160.0, 72.0) * scale, roundi(14.0 * scale), MUTED)
	# Contact name comes from Surface.surface_name through main, not a
	# second surface table. The original speed/gear card is unchanged.
	if not _telemetry_surface.is_empty():
		var surface_card := Rect2(hud.position + Vector2(0.0, 100.0) * scale, Vector2(202.0, 59.0) * scale)
		c.draw_style_box(_box(PANEL, EDGE, roundi(14.0 * scale)), surface_card)
		_text(c, "ПОКРЫТИЕ", surface_card.position + Vector2(101.0, 16.0) * scale, roundi(12.0 * scale), MUTED)
		_text(c, _telemetry_surface, surface_card.position + Vector2(101.0, 39.0) * scale, roundi(23.0 * scale), INK)
	for action in _rects:
		var r: Rect2 = _rects[action]
		var active := _is_active(action)
		match action:
			LEFT: active = active or _key(KEY_A) or _key(KEY_LEFT)
			RIGHT: active = active or _key(KEY_D) or _key(KEY_RIGHT)
			GAS: active = active or _key(KEY_W) or _key(KEY_UP)
			BRAKE: active = active or _key(KEY_S) or _key(KEY_DOWN)
			HANDBRAKE: active = active or _key(KEY_SPACE)
			REVERSE: active = active or _reverse_requested
		var accent := ICE
		if action == BRAKE: accent = RED
		if action == HANDBRAKE or action == REVERSE: accent = AMBER
		var fill := Color(0.075, 0.12, 0.15, 0.88)
		var outline := Color(accent, 0.55)
		if active:
			fill = Color(accent.r * 0.40, accent.g * 0.40, accent.b * 0.40, 0.97)
			outline = accent
		var corner := mini(roundi(18.0 * scale), roundi(r.size.y * 0.35))
		c.draw_style_box(_box(fill, outline, corner, 3 if active else 2), r)
		var center := r.get_center()
		var font_scale := minf(scale, r.size.x / 112.0)
		if action == LEFT or action == RIGHT:
			var direction := -1.0 if action == LEFT else 1.0
			var step := minf(r.size.x, r.size.y) * 0.22
			var p := center + Vector2(direction * step * 0.6, -step * 0.25)
			c.draw_line(p + Vector2(-direction * step, -step), p, INK, maxf(3.0, 6.0 * font_scale), true)
			c.draw_line(p, p + Vector2(-direction * step, step), INK, maxf(3.0, 6.0 * font_scale), true)
			_text(c, "ВЛЕВО" if action == LEFT else "ВПРАВО", center + Vector2(0.0, r.size.y * 0.32), roundi(15.0 * font_scale), MUTED)
		else:
			var title := ""
			var detail := ""
			match action:
				GAS:
					title = "ГАЗ"; detail = "W"
				BRAKE:
					title = "ТОРМОЗ"; detail = "S"
				HANDBRAKE:
					title = "РУЧНИК"; detail = "SPACE"
				REVERSE:
					title = "R" if _reverse_requested else "D"
					detail = "V  СТОП" if _telemetry_speed > 1.6 else "V  СМЕНА"
			_text(c, title, center - Vector2(0.0, r.size.y * 0.12), maxi(12, roundi((27.0 if action == REVERSE else 20.0) * font_scale)), INK)
			_text(c, detail, center + Vector2(0.0, r.size.y * 0.22), maxi(10, roundi(13.0 * font_scale)), MUTED)
