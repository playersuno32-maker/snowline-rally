extends Node3D
## Regression-only fixture preserving the verified four-band flat pad.
## No race, timer, duplicated surface mechanics or save state.
const Vehicle = preload("res://scripts/vehicle.gd")
const UI = preload("res://scripts/ui.gd")
const Track = preload("res://tests/fixtures/flat_pad.gd")
const ChaseCamera = preload("res://scripts/chase_camera.gd")
const Surface = preload("res://scripts/surface.gd")
const SurfaceFX = preload("res://scripts/surface_fx.gd")
var vehicle: CharacterBody3D
var hud: CanvasLayer
var track: Node3D
var camera: Camera3D
var effects: Node3D

func _ready() -> void:
	# Collect one normalized input snapshot before the vehicle's physics
	# tick. The vehicle remains the sole motion/state owner.
	process_physics_priority = -100
	_build_light()
	track = Track.new()
	track.name = "TestPad"
	add_child(track)
	vehicle = Vehicle.new()
	vehicle.name = "Vehicle"
	vehicle.transform = track.spawn_transform()
	add_child(vehicle)
	# The vehicle samples the actual track contact, not a HUD-selected type.
	# Connect before the first physics tick; track remains surface-map owner.
	vehicle.set_surface_sampler(Callable(track, "surface_at"))
	effects = SurfaceFX.new()
	effects.name = "SurfaceEffects"
	add_child(effects)
	effects.setup(vehicle, track)
	camera = ChaseCamera.new()
	camera.name = "ChaseCamera"
	add_child(camera)
	camera.setup(vehicle)
	hud = UI.new()
	hud.name = "ControlsHUD"
	add_child(hud)
	# Use actual current driving HUD and input while bypassing race menu ONLY in this fixture.
	hud.show_state({"state":"running", "mode":"time_attack", "elapsed":0., "countdown":0, "passed":0,"total":0,"progress_m":0.,"length_m":320.,"cargo":100.,"success":false,"reason":"","best_time":0.,"best_delivery_time":0.,"best_delivery_cargo":0.,"best_attack_time":0.,"new_record":false,"storage_ok":true})

func _physics_process(_delta: float) -> void:
	if not is_instance_valid(hud) or not is_instance_valid(vehicle):
		return
	var state: Dictionary = hud.sample_input()
	vehicle.set_controls(
		float(state.get("throttle",0.)),
		float(state.get("brake",0.)),
		float(state.get("steering",0.)),
		bool(state.get("handbrake",false)),
		bool(state.get("reverse",false))
	)

func _process(_delta: float) -> void:
	if is_instance_valid(hud) and is_instance_valid(vehicle):
		hud.update_telemetry(vehicle.speed_kmh(), vehicle.is_reverse(), Surface.surface_name(vehicle.current_surface_id()))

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
