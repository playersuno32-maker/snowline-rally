extends SceneTree
## Integration regression against real main scene. No writes to project,
## no transform/velocity manipulation, all movement via actual events.
var world: Node
var vehicle: CharacterBody3D
var hud: CanvasLayer
var camera: Camera3D
var failures: int = 0
var checks: int = 0
var extremes := {"max_speed":0.0,"max_floor_error":0.0,"max_camera_dist":0.0,"min_camera_cos":1.0}

func _initialize() -> void:
	call_deferred("run")

func gate(ok: bool, name: String, details: Variant = null) -> void:
	checks += 1
	print("CHECK ", "PASS" if ok else "FAIL", " ", name, " ", details)
	if not ok:
		failures += 1

func step(count: int) -> void:
	for i in range(count):
		await physics_frame
		await process_frame
		var speed: float = vehicle.call("speed_kmh")
		var err:float = absf(vehicle.global_position.y)
		extremes.max_speed = maxf(extremes.max_speed, speed)
		extremes.max_floor_error = maxf(extremes.max_floor_error, err)
		var back:Vector3 = vehicle.global_basis.z.normalized()
		var delta:Vector3 = camera.global_position - vehicle.global_position
		var planar := Vector3(delta.x,0,delta.z)
		if planar.length_squared()>0.0001:
			extremes.min_camera_cos = minf(extremes.min_camera_cos,planar.normalized().dot(back))
		extremes.max_camera_dist = maxf(extremes.max_camera_dist,delta.length())
		if not vehicle.global_transform.is_finite() or not camera.global_transform.is_finite() or not is_finite(speed):
			gate(false,"finite state", [vehicle.global_transform,camera.global_transform,speed])
			quit(2)
			return

func touch(index:int, action:String, down:bool, cancel:bool=false) -> void:
	var rects:Dictionary = hud.get("_rects")
	var box:Rect2 = rects[action]
	var event := InputEventScreenTouch.new()
	event.index=index
	event.position=box.get_center()
	event.pressed=down
	event.canceled=cancel
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func drag(index:int, action:String) -> void:
	var rects:Dictionary = hud.get("_rects")
	var box:Rect2 = rects[action]
	var event:=InputEventScreenDrag.new()
	event.index=index
	event.position=box.get_center()
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func key(code: Key, down:bool) -> void:
	var event:=InputEventKey.new()
	event.keycode=code
	event.physical_keycode=code
	event.pressed=down
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func state() -> Dictionary:
	return hud.call("sample_input")

func speed() -> float:
	return vehicle.call("speed_kmh")

func heading() -> Vector3:
	return -vehicle.global_basis.z.normalized()

func zero_input(s:Dictionary) -> bool:
	return s.throttle==0.0 and s.brake==0.0 and s.steering==0.0 and not s.handbrake and not s.reverse

func run() -> void:
	root.size=Vector2i(1280,720)
	var scene:PackedScene=load("res://tests/fixtures/flat_pad.tscn")
	world=scene.instantiate()
	root.add_child(world)
	current_scene=world
	await process_frame
	await process_frame
	vehicle=world.get("vehicle") as CharacterBody3D
	hud=world.get("hud") as CanvasLayer
	camera=world.get("camera") as Camera3D
	gate(vehicle!=null and hud!=null and camera!=null,"main composed actual references")
	if failures:
		quit(1);return
	await step(10)
	var rects:Dictionary = hud.get("_rects")
	gate(rects.size()==6,"six real controls",rects)
	gate(zero_input(state()),"neutral launch",state())
	gate(not bool(vehicle.call("is_reverse")),"D launch")
	var origin:=vehicle.global_position
	var original_heading:=heading()
	touch(0,"gas",true)
	await step(90)
	var fast:=speed()
	gate(fast>20.0 and vehicle.global_position.distance_to(origin)>4.0,"gas actual acceleration and travel",{"speed":fast,"delta":vehicle.global_position-origin})
	gate((vehicle.global_position-origin).dot(original_heading)>4.0,"forward travel")
	touch(1,"right",true)
	await step(26)
	var turned_heading:=heading()
	var steer_state:=state()
	gate(steer_state.throttle==1.0 and steer_state.steering==1.0,"two simultaneous indexed touch controls",steer_state)
	gate(turned_heading.dot(original_heading)<0.97,"right input changes actual heading",{"cos":turned_heading.dot(original_heading)})
	drag(1,"left")
	await step(12)
	gate(state().throttle==1.0 and state().steering==-1.0,"drag across steering pair")
	touch(1,"left",false)
	await step(4)
	gate(state().throttle==1.0 and state().steering==0.0,"one release leaves other finger active")
	touch(3,"reverse",true)
	touch(3,"reverse",false)
	await step(3)
	gate(not bool(vehicle.call("is_reverse")) and not state().reverse,"reverse selector locked while moving")
	touch(0,"gas",false)
	var prebrake:=speed()
	touch(2,"brake",true)
	await step(120)
	gate(speed()<maxf(0.5, prebrake*.05),"foot brake stops actual motion",{"before":prebrake,"after":speed()})
	gate(not bool(vehicle.call("is_reverse")) and not state().reverse,"holding brake does not select reverse",state())
	touch(2,"brake",false)
	await step(3)
	touch(4,"reverse",true)
	touch(4,"reverse",false)
	await step(4)
	gate(state().reverse and bool(vehicle.call("is_reverse")),"explicit stationary reverse selected")
	var reverse_origin:=vehicle.global_position
	var reverse_heading:=heading()
	touch(5,"gas",true)
	await step(70)
	gate(speed()>8.0 and (vehicle.global_position-reverse_origin).dot(reverse_heading)<-1.5 and float(vehicle.call("signed_speed_mps"))<0.0,"reverse drives backwards, no teleport",{"speed":speed(),"distance":(vehicle.global_position-reverse_origin).dot(reverse_heading)})
	touch(5,"gas",false)
	touch(6,"brake",true)
	await step(100)
	gate(speed()<0.5 and bool(vehicle.call("is_reverse")),"brake stops reverse without changing selected gear",speed())
	touch(6,"brake",false)
	touch(7,"reverse",true)
	touch(7,"reverse",false)
	await step(4)
	gate(not bool(vehicle.call("is_reverse")),"explicit forward gear restored")
	# Coast briefly under steering then engage handbrake with independent finger.
	touch(8,"gas",true)
	await step(90)
	touch(9,"left",true)
	await step(12)
	var hand_start:=speed()
	touch(10,"handbrake",true)
	await step(28)
	var hand_after:=speed()
	gate(state().handbrake and state().throttle==1.0 and state().steering==-1.0,"third indexed touch handbrake input",state())
	gate(absf(float(vehicle.call("slip_speed_mps")))>0.1 and hand_after<hand_start,"handbrake changes real velocity/traction",{"before":hand_start,"after":hand_after,"slip":vehicle.call("slip_speed_mps")})
	touch(10,"handbrake",false,true)
	await step(3)
	gate(not state().handbrake and state().throttle==1.0 and state().steering==-1.0,"cancel handbrake leaves other controls")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await step(4)
	gate(zero_input(state()),"focus loss clears all input",state())
	key(KEY_W,true)
	key(KEY_D,true)
	await step(6)
	gate(state().throttle==1.0 and state().steering==1.0,"keyboard gas/steer")
	key(KEY_W,false);key(KEY_D,false)
	await step(3)
	gate(zero_input(state()),"keyboard release")
	touch(11,"brake",true)
	await step(130)
	touch(11,"brake",false)
	await step(3)
	gate(speed()<0.5,"final stop",speed())
	gate(extremes.max_floor_error<0.15 and vehicle.is_on_floor(),"flat contact throughout",extremes)
	gate(extremes.min_camera_cos>0.05 and extremes.max_camera_dist<18.0,"camera finite and behind vehicle throughout",extremes)
	gate(vehicle.global_position.distance_to(origin)>2.0,"actual route displacement from spawn",vehicle.global_position-origin)
	print("SNOWLINE_INPUT_PHYSICS_QA ",checks-failures,"/",checks," ",extremes)
	quit(1 if failures else 0)
