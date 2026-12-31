extends CanvasLayer
## Mobile landscape HUD. Owns input intentions and presentation only.
## Physics/gear interlock belong to vehicle; telemetry and race state are read-only here.

signal start_requested(mode: String)
signal restart_requested
signal menu_requested
signal pause_requested
signal resume_requested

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
# The main controller supplies this entire snapshot. No race clock or
# cargo/record/progression calculations are owned by the UI.
var _snapshot: Dictionary = {"state":"menu","storage_ok":true}
var _state := "menu"
var _action_rects: Dictionary = {}
var _action_touches: Dictionary = {}
var _shortcut_keys: Dictionary = {}
var _overlay_panel := Rect2()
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
	if _state != "running":
		return {"throttle":0.0,"brake":0.0,"steering":0.0,"handbrake":false,"reverse":false}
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

## Present the main controller's authoritative race snapshot.
## Transitioning overlays removes stale drive input, never resumes on its own.
func show_state(snapshot: Dictionary) -> void:
	var next := String(snapshot.get("state","menu"))
	if next not in ["menu","countdown","running","paused","result"]:
		next = "menu"
	var changed := next != _state
	if not changed and snapshot == _snapshot:
		return
	_state = next
	_snapshot = snapshot.duplicate(true)
	if changed:
		_touches.clear()
		_keys.clear()
		_action_touches.clear()
		# Pause/resume does not unexpectedly shift the actual vehicle.
		_reverse_requested = _telemetry_reverse if next in ["running","paused"] else false
		_layout_actions(_layout_size)
	_redraw()

## Explicit reset clears all held controls and requested direction.
func clear_input(preserve_direction: bool = false) -> void:
	_touches.clear()
	_keys.clear()
	_action_touches.clear()
	_reverse_requested = _telemetry_reverse if preserve_direction else false
	_redraw()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		# Do not shift the vehicle on focus loss: retain its last actual gear.
		_touches.clear()
		_keys.clear()
		_action_touches.clear()
		_shortcut_keys.clear()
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
	_action_touches.clear()
	_layout_buttons(s)
	_layout_actions(s)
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

func _layout_actions(s: Vector2) -> void:
	_action_rects.clear()
	if s == Vector2.ZERO:
		return
	var scale := clampf(s.y / 720.0, 0.62, 1.20)
	var margin := 26.0 * scale
	var ow := minf(920.0 * scale, s.x - 2.0 * margin)
	var oh := minf(472.0 * scale, s.y - 2.0 * margin)
	if _state == "menu":
		_overlay_panel = Rect2((s - Vector2(ow,oh)) * 0.5, Vector2(ow,oh))
		var pad := 30.0 * scale
		var gap := 20.0 * scale
		var card_w := (ow - 2.0 * pad - gap) * 0.5
		var card_h := oh * 0.48
		var y := _overlay_panel.position.y + oh * 0.32
		_action_rects["time_attack"] = Rect2(Vector2(_overlay_panel.position.x+pad,y),Vector2(card_w,card_h))
		_action_rects["delivery"] = Rect2(Vector2(_overlay_panel.position.x+pad+card_w+gap,y),Vector2(card_w,card_h))
	elif _state in ["paused","result"]:
		ow = minf((690.0 if _state=="paused" else 760.0)*scale,s.x-2.0*margin)
		oh = minf((348.0 if _state=="paused" else 450.0)*scale,s.y-2.0*margin)
		_overlay_panel = Rect2((s-Vector2(ow,oh))*0.5,Vector2(ow,oh))
		var actions: Array = ["resume","restart","menu"] if _state=="paused" else ["restart","menu"]
		var padx := 30.0*scale
		var gap := 14.0*scale
		var bw := (ow-2.0*padx-gap*float(actions.size()-1))/float(actions.size())
		var bh := 82.0*scale
		for i in actions.size():
			_action_rects[actions[i]]=Rect2(Vector2(_overlay_panel.position.x+padx+i*(bw+gap),_overlay_panel.end.y-28.0*scale-bh),Vector2(bw,bh))
	else:
		var actions: Array = ["restart","pause","menu"] if _state=="running" else ["restart","menu"]
		var gap := 10.0*scale
		var bw := 106.0*scale
		var bh := 78.0*scale
		for i in actions.size():
			_action_rects[actions[i]]=Rect2(Vector2(s.x-margin-float(actions.size()-i)*(bw+gap)+gap,margin),Vector2(bw,bh))

func _action_at(point: Vector2) -> String:
	for action in _action_rects:
		if (_action_rects[action] as Rect2).has_point(point):
			return action
	return ""

func _dispatch_action(action: String) -> void:
	# Only currently shown actions are valid. A single release (or non-echo
	# keyboard edge) emits one intent, also cancels other fingers' actions.
	if not _action_rects.has(action):
		return
	_action_touches.clear()
	_touches.clear()
	_keys.clear()
	_redraw()
	match action:
		"time_attack": start_requested.emit("time_attack")
		"delivery": start_requested.emit("delivery")
		"restart": restart_requested.emit()
		"menu": menu_requested.emit()
		"pause": pause_requested.emit()
		"resume": resume_requested.emit()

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
	if _action_touches.has(index) or _touches.has(index):
		return true
	var command := _action_at(point)
	if not command.is_empty():
		_action_touches[index] = command
		_redraw()
		return true
	if _state != "running":
		return true
	var action := _target_at(point)
	if action.is_empty():
		return false
	_touches[index] = {"family": _family(action), "action": action}
	if action == REVERSE:
		_toggle_reverse()
	_redraw()
	return true

func _touch_move(index: int, point: Vector2) -> bool:
	if _action_touches.has(index):
		if String(_action_touches[index]) != _action_at(point):
			_action_touches.erase(index)
			_redraw()
		return true
	if _state != "running":
		return true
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

func _touch_end(index: int, point: Vector2, canceled: bool = false) -> bool:
	if _action_touches.has(index):
		var command := String(_action_touches[index])
		_action_touches.erase(index)
		if not canceled and command == _action_at(point):
			_dispatch_action(command)
		_redraw()
		return true
	if _state != "running":
		return true
	if not _touches.has(index):
		return false
	_touches.erase(index)
	_redraw()
	return true

func _input(event: InputEvent) -> void:
	var consumed := false
	if event is InputEventScreenTouch:
		if event.canceled or not event.pressed:
			consumed = _touch_end(event.index, event.position, event.canceled)
		else:
			consumed = _touch_start(event.index, event.position)
	elif event is InputEventScreenDrag:
		consumed = _touch_move(event.index, event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.device != InputEvent.DEVICE_ID_EMULATION:
		# Desktop clicks are useful for testing the same geometry. Emulated
		# mouse events from a real touch are ignored, never counted twice.
		consumed = _touch_start(-1, event.position) if event.pressed else _touch_end(-1,event.position)
	elif event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
		consumed = _touch_move(-1, event.position)
	elif event is InputEventKey:
		var code:Key = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
		if code in [KEY_ENTER,KEY_KP_ENTER,KEY_1,KEY_2,KEY_R,KEY_ESCAPE]:
			if event.pressed:
				if not event.echo and not _shortcut_keys.has(code):
					_shortcut_keys[code]=true
					var command := ""
					if _state=="menu":
						if code in [KEY_ENTER,KEY_KP_ENTER,KEY_1]: command="time_attack"
						elif code==KEY_2: command="delivery"
					elif code==KEY_R: command="restart"
					elif code==KEY_ESCAPE:
						if _state=="running": command="pause"
						elif _state=="paused": command="resume"
						else: command="menu"
					elif code in [KEY_ENTER,KEY_KP_ENTER] and _state=="paused": command="resume"
					if not command.is_empty(): _dispatch_action(command)
			else:
				_shortcut_keys.erase(code)
			consumed=true
		elif code in [KEY_W,KEY_A,KEY_S,KEY_D,KEY_UP,KEY_DOWN,KEY_LEFT,KEY_RIGHT,KEY_SPACE,KEY_V]:
			if _state!="running":
				if not event.pressed:_keys.erase(code)
				consumed=true
			elif event.pressed:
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
	if _state in ["menu","paused","result"]:
		_draw_overlay(c, s, scale)
		return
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
	_draw_race_hud(c,s,scale,margin)
	if _state=="countdown":
		_draw_countdown(c,s,scale)
		return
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

func _mode_title() -> String:
	return "Доставка" if String(_snapshot.get("mode","time_attack"))=="delivery" else "Time Attack"

func _time_text(seconds: float) -> String:
	if not is_finite(seconds) or seconds < 0.0:
		return "00:00.00"
	var ticks:=roundi(minf(seconds,359999.99)*100.0)
	var minutes:=floori(float(ticks)/6000.0)
	var secs:=floori(float(ticks%6000)/100.0)
	return "%02d:%02d.%02d"%[minutes,secs,ticks%100]

func _record_text(seconds: float) -> String:
	return _time_text(seconds) if is_finite(seconds) and seconds > 0.0 else "НЕТ РЕКОРДА"

func _fit_text(c: Control, value: String, center: Vector2, max_size: int, max_width: float, color: Color) -> void:
	var font:=ThemeDB.fallback_font
	var size:=maxi(10,max_size)
	while size>10 and font.get_string_size(value,HORIZONTAL_ALIGNMENT_LEFT,-1,size).x>max_width:
		size-=1
	_text(c,value,center,size,color)

func _action_active(action:String)->bool:
	return _action_touches.values().has(action)

func _draw_action(c:Control,action:String,scale:float)->void:
	if not _action_rects.has(action):
		return
	var rect:Rect2=_action_rects[action]
	var active:=_action_active(action)
	var accent:=ICE if action=="resume" or action=="restart" else EDGE
	var fill:=Color(0.08,0.14,0.18,0.93)
	if action=="resume":fill=Color(0.13,0.28,0.34,0.96)
	if active:fill=Color(0.24,0.43,0.48,0.98)
	c.draw_style_box(_box(fill,accent,roundi(14.*scale),3 if active else 2),rect)
	var label:=""
	var hint:=""
	match action:
		"restart": label="ЗАНОВО";hint="R"
		"menu": label="МЕНЮ";hint="ESC" if _state in ["countdown","result"] else ""
		"pause": label="ПАУЗА";hint="ESC"
		"resume": label="ПРОДОЛЖИТЬ";hint="ESC"
	_fit_text(c,label,rect.get_center()-Vector2(0.,8.*scale),roundi(18.*scale),rect.size.x-12.*scale,INK)
	if not hint.is_empty():
		_text(c,hint,rect.get_center()+Vector2(0.,17.*scale),roundi(13.*scale),MUTED)

func _draw_race_hud(c:Control,s:Vector2,scale:float,margin:float)->void:
	# Time/progress are formatted from the controller snapshot only.
	var w:=minf(350.*scale,maxf(180.*scale,s.x-620.*scale))
	var box:=Rect2(Vector2((s.x-w)*.5,margin),Vector2(w,105.*scale))
	c.draw_style_box(_box(PANEL,EDGE,roundi(15.*scale)),box)
	var x:=box.get_center().x
	_text(c,_mode_title(),Vector2(x,box.position.y+15.*scale),roundi(14.*scale),MUTED)
	_text(c,_time_text(float(_snapshot.get("elapsed",0.0))),Vector2(x,box.position.y+45.*scale),roundi(36.*scale),INK)
	var p:=int(_snapshot.get("passed",0));var total:=int(_snapshot.get("total",0))
	var length:=maxf(0.,float(_snapshot.get("length_m",0.0)))
	var distance:=clampf(float(_snapshot.get("progress_m",0.0)),0.,length)
	var text:="ТОЧКИ %d/%d   %d/%d м"%[p,total,roundi(distance),roundi(length)]
	_fit_text(c,text,Vector2(x,box.position.y+78.*scale),roundi(17.*scale),box.size.x-18.*scale,MUTED)
	var bar:=Rect2(box.position+Vector2(13.*scale,90.*scale),Vector2(box.size.x-26.*scale,5.*scale))
	c.draw_rect(bar,Color(.20,.30,.35,.85))
	if length>0.0:
		c.draw_rect(Rect2(bar.position,Vector2(bar.size.x*distance/length,bar.size.y)),ICE)
	if String(_snapshot.get("mode","time_attack"))=="delivery":
		var cargo:=clampf(float(_snapshot.get("cargo",100.0)),0.,100.)
		var card:=Rect2(Vector2(margin,margin+(166. if not _telemetry_surface.is_empty() else 100.)*scale),Vector2(202.,70.)*scale)
		c.draw_style_box(_box(PANEL,EDGE,roundi(14.*scale)),card)
		var color:=ICE if cargo>=70. else (AMBER if cargo>=35. else RED)
		_text(c,"ГРУЗ",card.position+Vector2(44.,24.)*scale,roundi(14.*scale),MUTED)
		_text(c,"%d%%"%roundi(cargo),card.position+Vector2(145.,24.)*scale,roundi(24.*scale),color)
		var gauge:=Rect2(card.position+Vector2(13.,47.)*scale,Vector2(176.,8.)*scale)
		c.draw_rect(gauge,Color(.18,.26,.31,.94))
		c.draw_rect(Rect2(gauge.position,Vector2(gauge.size.x*cargo/100.,gauge.size.y)),color)
	for action in _action_rects:
		_draw_action(c,action,scale)

func _draw_countdown(c:Control,s:Vector2,scale:float)->void:
	var box:=Rect2((s-Vector2(240.,188.)*scale)*.5,Vector2(240.,188.)*scale)
	c.draw_style_box(_box(Color(.045,.076,.107,.92),ICE,roundi(23.*scale),2),box)
	var count:=ceili(float(_snapshot.get("countdown",0.0)))
	var title:=str(count) if count>0 else "СТАРТ"
	_fit_text(c,title,box.get_center()-Vector2(0.,13.*scale),roundi((86. if count>0 else 43.)*scale),box.size.x-20.*scale,INK)
	_text(c,"ПРИГОТОВЬСЯ",box.get_center()+Vector2(0.,65.*scale),roundi(17.*scale),MUTED)

func _draw_menu_card(c:Control,action:String,scale:float)->void:
	var box:Rect2=_action_rects[action]
	var is_delivery:=action=="delivery"
	var accent:=AMBER if is_delivery else ICE
	var active:=_action_active(action)
	var fill:=Color(.083,.145,.174,.97) if not active else Color(.16,.30,.35,1.)
	c.draw_style_box(_box(fill,accent,roundi(18.*scale),3 if active else 2),box)
	var x:=box.get_center().x
	var y:=box.position.y
	var h:=box.size.y
	_text(c,"2" if is_delivery else "1 / ENTER",Vector2(x,y+h*.12),roundi(15.*scale),accent)
	_fit_text(c,"Доставка" if is_delivery else "Time Attack",Vector2(x,y+h*.30),roundi(36.*scale),box.size.x-22.*scale,INK)
	var detail:="Сохрани груз до финиша" if is_delivery else "Пройди трассу быстрее"
	_fit_text(c,detail,Vector2(x,y+h*.47),roundi(20.*scale),box.size.x-20.*scale,MUTED)
	c.draw_line(Vector2(box.position.x+18.*scale,y+h*.59),Vector2(box.end.x-18.*scale,y+h*.59),EDGE,1.,true)
	var record:=float(_snapshot.get("best_delivery_time" if is_delivery else "best_attack_time",0.0))
	_text(c,"ЛИЧНЫЙ РЕКОРД",Vector2(x,y+h*.69),roundi(13.*scale),MUTED)
	_fit_text(c,_record_text(record),Vector2(x,y+h*.82),roundi(25.*scale),box.size.x-18.*scale,accent)
	if is_delivery and record>0.0:
		_text(c,"Груз %d%%"%roundi(clampf(float(_snapshot.get("best_delivery_cargo",0.0)),0.,100.)),Vector2(x,y+h*.94),roundi(14.*scale),MUTED)

func _draw_overlay(c:Control,s:Vector2,scale:float)->void:
	c.draw_rect(Rect2(Vector2.ZERO,s),Color(.025,.047,.064,.72))
	var panel:=_overlay_panel
	c.draw_style_box(_box(Color(.043,.078,.103,.97),EDGE,roundi(24.*scale),2),panel)
	var x:=panel.get_center().x
	var y:=panel.position.y
	var h:=panel.size.y
	if _state=="menu":
		_fit_text(c,"Snowline Rally",Vector2(x,y+h*.14),roundi(54.*scale),panel.size.x-35.*scale,INK)
		_fit_text(c,"ВЫБЕРИ РЕЖИМ",Vector2(x,y+h*.244),roundi(19.*scale),panel.size.x-32.*scale,ICE)
		for a in ["time_attack","delivery"]:
			if _action_rects.has(a):_draw_menu_card(c,a,scale)
		var storage:=bool(_snapshot.get("storage_ok",true))
		var footer:="Рекорды сохраняются отдельно" if storage else "Хранилище недоступно. Рекорды только в этой сессии."
		_fit_text(c,footer,Vector2(x,y+h*.91),roundi(17.*scale),panel.size.x-30.*scale,MUTED if storage else AMBER)
	elif _state=="paused":
		_fit_text(c,"ПАУЗА",Vector2(x,y+h*.18),roundi(46.*scale),panel.size.x-24.*scale,INK)
		_text(c,_mode_title()+"   "+_time_text(float(_snapshot.get("elapsed",0.))),Vector2(x,y+h*.36),roundi(25.*scale),ICE)
		_fit_text(c,"Продолжи, когда будешь готов",Vector2(x,y+h*.50),roundi(19.*scale),panel.size.x-24.*scale,MUTED)
	else:
		var success:=bool(_snapshot.get("success",false))
		var record:=bool(_snapshot.get("new_record",false)) and success
		var accent:=ICE if success else RED
		_fit_text(c,"ФИНИШ" if success else "ЗАЕЗД НЕ ЗАВЕРШЁН",Vector2(x,y+h*.13),roundi(39.*scale),panel.size.x-24.*scale,accent)
		_text(c,_mode_title(),Vector2(x,y+h*.23),roundi(16.*scale),MUTED)
		_text(c,_time_text(float(_snapshot.get("elapsed",0.))),Vector2(x,y+h*.37),roundi(48.*scale),INK)
		var rec:=float(_snapshot.get("best_time",0.0))
		var best_line:="РЕКОРД  "+_record_text(rec) if not record else "НОВЫЙ РЕКОРД  "+_record_text(rec)
		_fit_text(c,best_line,Vector2(x,y+h*.49),roundi(21.*scale),panel.size.x-26.*scale,AMBER if record else MUTED)
		var info:=""
		if String(_snapshot.get("mode","time_attack"))=="delivery":
			info="Груз %d%%"%roundi(clampf(float(_snapshot.get("cargo",0.0)),0.,100.))
		var reason:=String(_snapshot.get("reason","")).strip_edges()
		if not reason.is_empty():
			if not info.is_empty():info+="   |   "
			info+=reason
		if not info.is_empty():
			_fit_text(c,info,Vector2(x,y+h*.58),roundi(19.*scale),panel.size.x-36.*scale,INK)
		if not bool(_snapshot.get("storage_ok",true)):
			_fit_text(c,"Рекорд не записан: хранилище недоступно",Vector2(x,y+h*.66),roundi(15.*scale),panel.size.x-26.*scale,AMBER)
	for action in _action_rects:
		if action not in ["time_attack","delivery"]:_draw_action(c,action,scale)
