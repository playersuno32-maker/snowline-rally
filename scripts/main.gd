extends Node3D
## Snowline Rally composition + authoritative run state only.
## The track owns gates/geometry, vehicle owns movement and contacts,
## UI owns input, Save owns persistent records, and SurfaceFX owns effects.
const Vehicle = preload("res://scripts/vehicle.gd")
const UI = preload("res://scripts/ui.gd")
const Track = preload("res://scripts/track.gd")
const ChaseCamera = preload("res://scripts/chase_camera.gd")
const Surface = preload("res://scripts/surface.gd")
const SurfaceFX = preload("res://scripts/surface_fx.gd")
const Save = preload("res://scripts/save.gd")

const MENU:="menu"
const COUNTDOWN:="countdown"
const RUNNING:="running"
const PAUSED:="paused"
const RESULT:="result"
const TIME_ATTACK:="time_attack"
const DELIVERY:="delivery"
const START_COUNTDOWN:=3.0
const DELIVERY_STOP_KMH:=1.0
const DELIVERY_STOP_SEC:=.4
const CARGO_SAFE_IMPACT_MPS:=3.5
const CARGO_DAMAGE_PER_MPS:=5.5

# Dispatch after actual movement and FX. No state or rules in this helper;
# both the pre-step and the post-step belong to this controller.
class PostPhysicsStep extends Node:
	var controller:Node
	func _physics_process(delta:float)->void:
		if is_instance_valid(controller):
			controller._after_vehicle_step(delta)

var vehicle:CharacterBody3D
var hud:CanvasLayer
var track:Node3D
var camera:Camera3D
var effects:Node3D
var save:RefCounted

var state:=MENU
var mode:=TIME_ATTACK
var elapsed:=0.0
var countdown:=0.0
var cargo:=100.0
var passed:=0
var total:=0
var progress_m:=0.0
var length_m:=0.0
var success:=false
var reason:=""
var new_record:=false

var _initialized:=false
var _paused_from:=RUNNING
var _previous_position:=Vector3.ZERO
var _delivery_finish_armed:=false
var _delivery_stop_time:=0.0
var _post_step:PostPhysicsStep
var _last_snapshot:Dictionary={}

func _ready()->void:
	process_physics_priority=-100
	_build_light()
	track=Track.new()
	track.name="RallyTrack"
	add_child(track)
	vehicle=Vehicle.new()
	vehicle.name="Vehicle"
	vehicle.transform=track.spawn_transform()
	add_child(vehicle)
	# Explicit dependency: each physical wheel samples the actual track.
	vehicle.set_surface_sampler(Callable(track,"surface_at"))
	vehicle.impacted.connect(_on_vehicle_impact)
	effects=SurfaceFX.new()
	effects.name="SurfaceEffects"
	add_child(effects)
	effects.setup(vehicle,track)
	camera=ChaseCamera.new()
	camera.name="ChaseCamera"
	add_child(camera)
	camera.setup(vehicle)
	save=Save.new()
	save.load_records()
	hud=UI.new()
	hud.name="ControlsHUD"
	add_child(hud)
	hud.start_requested.connect(start_run)
	hud.restart_requested.connect(restart_run)
	hud.menu_requested.connect(show_menu)
	hud.pause_requested.connect(pause_run)
	hud.resume_requested.connect(resume_run)
	_post_step=PostPhysicsStep.new()
	_post_step.name="AuthoritativePostPhysicsStep"
	_post_step.controller=self
	_post_step.process_physics_priority=110
	add_child(_post_step)
	_initialized=true
	_reset_session()
	_publish(true)

func start_run(requested_mode:String)->void:
	## Intent from UI, not a direct write to timer/progress/physics elsewhere.
	if not _initialized or requested_mode not in [TIME_ATTACK,DELIVERY]:
		return
	if state not in [MENU,RESULT]:
		return
	mode=requested_mode
	_begin_countdown()

func restart_run()->void:
	## Works from menu, countdown, running, paused or result without saving
	## a partial run. A fresh attempt always starts with a three-second count.
	if not _initialized:return
	_begin_countdown()

func show_menu()->void:
	if not _initialized:return
	if state==MENU:return
	state=MENU
	_reset_session()
	_publish(true)

func pause_run()->void:
	if not _initialized or state not in [RUNNING,COUNTDOWN]:return
	_paused_from=state
	state=PAUSED
	_freeze_world(true)
	_publish(true)

func resume_run()->void:
	if not _initialized or state!=PAUSED:return
	# No held pedal survives a focus loss/pause. UI synchronizes the
	# requested gear from current telemetry when presenting this transition.
	hud.clear_input(true)
	_neutralize()
	state=_paused_from if _paused_from in [RUNNING,COUNTDOWN] else RUNNING
	if state==RUNNING:
		_previous_position=vehicle.global_position
		_set_world_active(true)
	else:
		_set_world_active(false)
	_publish(true)

func _begin_countdown()->void:
	# Freeze before changing transforms; every previous run state is discarded.
	state=COUNTDOWN
	_reset_session()
	countdown=START_COUNTDOWN
	_publish(true)

func _reset_session()->void:
	_freeze_world()
	elapsed=0.0
	countdown=0.0
	cargo=100.0
	success=false
	reason=""
	new_record=false
	_paused_from=RUNNING
	_delivery_finish_armed=false
	_delivery_stop_time=0.0
	track.reset_progress()
	vehicle.global_transform=track.spawn_transform()
	vehicle.reset_motion()
	vehicle.set_cargo_visible(mode==DELIVERY)
	effects.reset()
	hud.clear_input()
	_previous_position=vehicle.global_position
	var initial:Dictionary=track.advance(_previous_position,_previous_position)
	_apply_progress(initial)
	length_m=float(track.length_m())
	camera.snap_to_target()
	_neutralize()

func _neutralize()->void:
	if is_instance_valid(vehicle):
		vehicle.set_controls(0.0,0.0,0.0,false,vehicle.is_reverse())

func _set_world_active(active:bool)->void:
	if is_instance_valid(vehicle):
		vehicle.set_physics_process(active)
	if is_instance_valid(effects):
		effects.set_enabled(active)
	if is_instance_valid(camera):
		camera.set_process(active)

func _freeze_world(preserve_direction:bool=false)->void:
	if is_instance_valid(hud):hud.clear_input(preserve_direction)
	_neutralize()
	_set_world_active(false)

func _physics_process(delta:float)->void:
	if not _initialized:return
	# Exact pre-step: controls are neutral during countdown, menu, pause
	# and result. Only the vehicle script performs movement.
	if state==COUNTDOWN:
		countdown=maxf(0.0,countdown-delta)
		if countdown<.000001:countdown=0.0
		_neutralize()
		return
	if state!=RUNNING:return
	var input:Dictionary=hud.sample_input()
	vehicle.set_controls(
		float(input.get("throttle",0.)),
		float(input.get("brake",0.)),
		float(input.get("steering",0.)),
		bool(input.get("handbrake",false)),
		bool(input.get("reverse",false))
	)

func _after_vehicle_step(delta:float)->void:
	if not _initialized:return
	# The final countdown step itself never advances race time or motion.
	# Unlock the car now so the following physics step is the first run tick.
	if state==COUNTDOWN:
		if countdown<=0.0:
			hud.clear_input()
			_neutralize()
			_previous_position=vehicle.global_position
			state=RUNNING
			_set_world_active(true)
			_publish(true)
		return
	if state!=RUNNING:return
	elapsed+=delta
	var current:=vehicle.global_position
	var report:Dictionary=track.advance(_previous_position,current)
	_previous_position=current
	_apply_progress(report)
	# Strong impacts were emitted by actual vehicle collisions/landings
	# during the just-completed movement. Failure takes precedence even if
	# the same step crossed the finish or stopped in the delivery bay.
	if mode==DELIVERY and cargo<=0.0:
		_finish(false,"Груз разрушен")
		return
	if bool(report.get("finish_crossed",false)):
		if not bool(report.get("all_checkpoints",false)):
			_finish(false,"Пропущена контрольная точка")
			return
		if mode==TIME_ATTACK:
			_finish(true,"Все контрольные точки пройдены")
			return
		_delivery_finish_armed=true
	if mode==DELIVERY and _delivery_finish_armed:
		# The valid forward finish must have been crossed with every gate.
		# A delivery may overshoot then reverse into the actual marked bay,
		# but must stay inside it and below 1 km/h for 0.4 consecutive seconds.
		if bool(report.get("inside_finish",false)) and vehicle.speed_kmh()<DELIVERY_STOP_KMH:
			_delivery_stop_time+=delta
			if _delivery_stop_time+0.000001>=DELIVERY_STOP_SEC:
				_finish(true,"Груз доставлен")
		else:
			_delivery_stop_time=0.0

func _apply_progress(report:Dictionary)->void:
	passed=int(report.get("passed",0))
	total=int(report.get("total",0))
	progress_m=float(report.get("progress_m",0.0))

func _on_vehicle_impact(speed_loss_mps:float)->void:
	if state!=RUNNING or mode!=DELIVERY or not is_finite(speed_loss_mps):
		return
	if speed_loss_mps>CARGO_SAFE_IMPACT_MPS:
		cargo=clampf(cargo-(speed_loss_mps-CARGO_SAFE_IMPACT_MPS)*CARGO_DAMAGE_PER_MPS,0.0,100.0)

func _finish(valid:bool,message:String)->void:
	# Only one valid completed result may be accepted. No restart, pause,
	# invalid gate crossing, interrupted run or empty cargo reaches Save.
	if state!=RUNNING:return
	success=valid and is_finite(elapsed) and elapsed>0.0 and (mode!=DELIVERY or cargo>0.0)
	reason=message
	new_record=false
	state=RESULT
	_freeze_world()
	if success:
		new_record=save.record_result(mode,elapsed,cargo if mode==DELIVERY else 0.0)
	_publish(true)

func get_snapshot()->Dictionary:
	var storage_ok:=true
	var attack_best:=0.0
	var delivery_best:=0.0
	var delivery_cargo:=0.0
	if is_instance_valid(save):
		storage_ok=bool(save.storage_ok)
		attack_best=float(save.best_time(TIME_ATTACK))
		delivery_best=float(save.best_time(DELIVERY))
		delivery_cargo=float(save.best_cargo())
	return {
		"state":state,"mode":mode,"elapsed":elapsed,"countdown":countdown,
		"passed":passed,"total":total,"progress_m":progress_m,"length_m":length_m,
		"cargo":cargo,"success":success,"reason":reason,
		"best_time":attack_best if mode==TIME_ATTACK else delivery_best,
		"best_attack_time":attack_best,"best_delivery_time":delivery_best,
		"best_delivery_cargo":delivery_cargo,"new_record":new_record,
		"storage_ok":storage_ok
	}

func _process(_delta:float)->void:
	if _initialized:_publish(false)

func _publish(force:bool)->void:
	if not is_instance_valid(hud) or not is_instance_valid(vehicle):return
	# Telemetry first: the UI's transition logic can retain the actual gear
	# on pause/resume while discarding every held touch/key intention.
	hud.update_telemetry(vehicle.speed_kmh(),vehicle.is_reverse(),Surface.surface_name(vehicle.current_surface_id()))
	var snapshot:=get_snapshot()
	if force or snapshot!=_last_snapshot:
		_last_snapshot=snapshot
		hud.show_state(snapshot)

func _notification(what:int)->void:
	# HTML5/mobile focus loss may pause the browser's animation clock. The
	# authoritative timer counts completed physics steps only and never
	# resumes automatically on a focus-in event. Countdown is pausable too.
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT or what==NOTIFICATION_WM_WINDOW_FOCUS_OUT or what==NOTIFICATION_APPLICATION_PAUSED:
		if _initialized:
			pause_run()
func _build_light() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color("#8aa9c1")
	sky_material.sky_horizon_color = Color("#d5e3e5")
	sky_material.ground_bottom_color = Color("#778789")
	sky_material.ground_horizon_color = Color("#bdcdcf")
	sky_material.sky_curve = .19
	sky_material.ground_curve = .23
	var sky := Sky.new()
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("#dce6ea")
	environment.ambient_light_energy = .64
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	var world := WorldEnvironment.new()
	world.name = "OutdoorEnvironment"
	world.environment = environment
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.name = "Daylight"
	sun.light_color = Color("#fff2df")
	sun.light_energy = 1.12
	sun.light_specular = .38
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 55.
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.shadow_bias = .045
	sun.shadow_normal_bias = .55
	add_child(sun)
	sun.rotation_degrees = Vector3(-48.,-37.,0.)
