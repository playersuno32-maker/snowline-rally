extends SceneTree
## Independent deterministic actual contact/vehicle controls on same flat
## collision plane. Each material has identical route & target speed.
const Surface=preload("res://scripts/surface.gd")
var vehicle:CharacterBody3D
var world:Node3D
var test_surface:=Surface.ASPHALT
var split:=false
var results:Array[Dictionary]=[]
var failures:Array[String]=[]

func _initialize()->void:call_deferred("run")
func sampler(p:Vector3)->int:
	if split:return Surface.SNOW if p.z<0. else Surface.ASPHALT
	return test_surface

func frames(n:int)->void:
	for i in n:await physics_frame

func check(ok:bool,label:String)->void:
	if not ok:failures.append(label)
	print("S3_SURFACE_CHECK ",label," ",ok)

func reset_at(position:Vector3,id:int)->void:
	test_surface=id
	vehicle.position=position;vehicle.rotation=Vector3.ZERO;vehicle.reset_motion()
	await frames(16)

func accelerate_to(target:float)->bool:
	vehicle.set_controls(1.,0.,0.,false,false)
	for i in 600:
		await physics_frame
		if vehicle.speed_kmh()/3.6>=target:return true
	return false

func run()->void:
	world=Node3D.new();root.add_child(world)
	var floor:=StaticBody3D.new();floor.collision_layer=1
	var collider:=CollisionShape3D.new();var shape:=BoxShape3D.new();shape.size=Vector3(420,.50,420)
	collider.shape=shape;floor.add_child(collider);floor.position.y=-.25;world.add_child(floor)
	vehicle=load("res://scripts/vehicle.gd").new()
	vehicle.set_surface_sampler(Callable(self,"sampler"))
	world.add_child(vehicle)
	for id in 4:
		await reset_at(Vector3.ZERO,id)
		var ids:PackedInt32Array=vehicle.contact_surface_ids()
		check(ids==PackedInt32Array([id,id,id,id]) and vehicle.current_surface_id()==id,Surface.surface_name(id)+" all actual four tyre IDs")
		var contacts:PackedVector3Array=vehicle.wheel_contacts()
		check(contacts.size()==4 and absf(contacts[0].y)<.001 and absf(contacts[3].y)<.001,Surface.surface_name(id)+" four actual ray ground coords")
		vehicle.set_controls(1.,0.,0.,false,false);await frames(120)
		var accel:float=vehicle.speed_kmh()
		await reset_at(Vector3.ZERO,id)
		check(await accelerate_to(10.),Surface.surface_name(id)+" accelerates to fixed brake speed")
		var start_v:float=vehicle.speed_kmh()/3.6;var start_z:=vehicle.position.z
		vehicle.set_controls(0.,1.,0.,false,false)
		var brake_frames:=0
		while vehicle.speed_kmh()>.06 and brake_frames<360:
			await physics_frame;brake_frames+=1
		var brake_distance:=start_z-vehicle.position.z
		check(vehicle.speed_kmh()<.07,Surface.surface_name(id)+" true stop under brake")
		await reset_at(Vector3.ZERO,id)
		check(await accelerate_to(10.),Surface.surface_name(id)+" accelerates to fixed turn speed")
		vehicle.set_controls(0.,0.,.65,false,false)
		var peak_slip:=0.
		for i in 45:
			await physics_frame
			peak_slip=maxf(peak_slip,absf(vehicle.slip_speed_mps()))
		results.append({"id":id,"name":Surface.surface_name(id),"speed_after_2s_kmh":accel,"brake_start_mps":start_v,"brake_distance_m":brake_distance,"brake_time_s":brake_frames/60.,"coast_turn_max_slip_mps":peak_slip})
		print("S3_SURFACE_METRICS ",JSON.stringify(results[-1]))
	check(results[0].speed_after_2s_kmh>results[1].speed_after_2s_kmh and results[1].speed_after_2s_kmh>results[2].speed_after_2s_kmh and results[2].speed_after_2s_kmh>results[3].speed_after_2s_kmh,"different throttle acceleration, mud slowest")
	check(results[1].brake_distance_m>results[0].brake_distance_m*1.22 and results[2].brake_distance_m>results[1].brake_distance_m*1.40,"gravel brakes longer, snow longest")
	check(results[2].coast_turn_max_slip_mps>results[0].coast_turn_max_slip_mps*1.5 and results[1].coast_turn_max_slip_mps>results[0].coast_turn_max_slip_mps,"real snow and gravel lateral grip differences")
	split=true
	await reset_at(Vector3(0,0,.7),Surface.ASPHALT)
	var split_ids:PackedInt32Array=vehicle.contact_surface_ids()
	var split_grip:float=vehicle.surface_coefficients().lateral_grip
	check(split_ids==PackedInt32Array([2,2,0,0]),"front axle snow, rear asphalt actual straddle")
	check(absf(split_grip-(8.8+2.6)*.5)<.001,"split grip equal four-tyre blend")
	await reset_at(Vector3(0,0,6.),Surface.ASPHALT)
	vehicle.set_controls(1.,0.,0.,false,false)
	var previous:float=vehicle.speed_kmh()/3.6
	var max_step:=0.;var saw_split:=false
	var max_grip_step:=0.;var last_grip:float=vehicle.surface_coefficients().lateral_grip
	for i in 180:
		await physics_frame
		var sp:float=vehicle.speed_kmh()/3.6
		var ids:PackedInt32Array=vehicle.contact_surface_ids()
		var grip:float=vehicle.surface_coefficients().lateral_grip
		max_step=maxf(max_step,absf(sp-previous));previous=sp
		max_grip_step=maxf(max_grip_step,absf(grip-last_grip));last_grip=grip
		if ids[0]!=ids[2]:saw_split=true
	check(saw_split and vehicle.current_surface_id()==Surface.SNOW,"drive through real mixed axle transition")
	check(max_step<.20 and max_grip_step<.8,"smooth per-frame speed/coefficient continuity")
	print("S3_TRANSITION_METRICS ",JSON.stringify({"max_speed_delta_mps":max_step,"max_grip_delta_per_frame":max_grip_step,"split_grip":split_grip,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
