extends SceneTree
## QA only. Real InputEventScreenTouch drives the game scene continuously.
## Never modifies vehicle pose/velocity/gear, surface IDs or effects.
var scene:Node
var vehicle:CharacterBody3D
var track:Node3D
var hud:CanvasLayer
var fx:Node3D
var camera:Camera3D
var checks:int=0
var failures:int=0
var ticks:int=0
var impact_count:int=0
var last_id:int=-1
var previous:Vector3
var max_delta:float=0.0
var max_floor:float=0.0
var drive_samples:Array[Dictionary]=[]
var zones:Array[int]=[]
var zone_data:Dictionary={}
var hud_names:Dictionary={}
var full_contacts:Dictionary={}
var stats_history:Array[Dictionary]=[]
var observed_invalid:int=0
var boundary_contacts:int=0
var contact_samples:int=0
var contact_mismatches:int=0
var mark_samples:int=0
var mark_mismatches:int=0
var mid_frames:Dictionary={}
var max_camera_distance:float=0.0
var min_camera_back_dot:float=1.0

func _initialize()->void:
	call_deferred("run")

func check(ok:bool,label:String,metric:Variant=null)->void:
	checks+=1
	if not ok:failures+=1
	print("CHECK ", "PASS" if ok else "FAIL"," ",label," ",metric)

func touch(index:int,action:String,down:bool)->void:
	var rs:Dictionary=hud.get("_rects")
	var box:Rect2=rs[action]
	var e:=InputEventScreenTouch.new()
	e.index=index
	e.position=box.get_center()
	e.pressed=down
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func speed()->float:
	return float(vehicle.call("speed_kmh"))

func current_id()->int:
	return int(vehicle.call("current_surface_id"))

func get_stats()->Dictionary:
	# Contract provided by FX owner; use actual reported counters.
	if fx.has_method("debug_stats"):
		return fx.call("debug_stats")
	if fx.has_method("stats"):
		return fx.call("stats")
	if fx.has_method("get_stats"):
		return fx.call("get_stats")
	return {}

func sample()->void:
	var p:=vehicle.global_position
	max_delta=maxf(max_delta,p.distance_to(previous))
	max_floor=maxf(max_floor,absf(p.y))
	previous=p
	var id:=current_id()
	var contacts:Variant=vehicle.call("contact_surface_ids")
	var wheels:Variant=vehicle.call("wheel_contacts")
	var stats:Dictionary=get_stats()
	if contacts.size()==4 and wheels.size()==4:
		for i in range(4):
			var at:int=int(track.call("surface_at",wheels[i]))
			contact_samples+=1
			if at!=int(contacts[i]):
				contact_mismatches+=1
	var name:String=str(hud.get("_telemetry_surface"))
	var cam_delta:=camera.global_position-p
	var back:=vehicle.global_basis.z.normalized()
	var hvec:=Vector3(cam_delta.x,0,cam_delta.z)
	if hvec.length_squared()>.0001:
		min_camera_back_dot=minf(min_camera_back_dot,hvec.normalized().dot(back))
	max_camera_distance=maxf(max_camera_distance,cam_delta.length())
	if id not in [0,1,2,3]:
		observed_invalid+=1
		return
	if id!=last_id:
		if not id in zones:
			zones.append(id)
			zone_data[id]={"entry_z":p.z,"entry_speed":speed(),"highest":speed(),"min":speed(),"exit_z":p.z,"exit_speed":speed(),"first_tick":ticks,"last_tick":ticks}
		print("ZONE_ENTER ",id," tick=",ticks," p=",p," speed=",speed()," contacts=",contacts," hud=",name)
		last_id=id
	var zdata:Dictionary=zone_data[id]
	zdata.highest=maxf(zdata.highest,speed())
	zdata.min=minf(zdata.min,speed())
	zdata.exit_speed=speed()
	zdata.exit_z=p.z
	zdata.last_tick=ticks
	zone_data[id]=zdata
	if not name.is_empty():
		hud_names[id]=name
	if contacts.size()==4:
		if int(contacts[0])==id and int(contacts[1])==id and int(contacts[2])==id and int(contacts[3])==id:
			full_contacts[id]=true
		if int(contacts[0])!=int(contacts[1]) or int(contacts[0])!=int(contacts[2]) or int(contacts[0])!=int(contacts[3]):
			boundary_contacts+=1
	if ticks%12==0:
		# Human-readable actual drive data for capture frame selection.
		var record={"tick":ticks,"seconds":ticks/60.0,"z":p.z,"x":p.x,"id":id,"ids":contacts,"speed":speed(),"slip":vehicle.call("slip_speed_mps"),"hud":name,"fx":stats}
		drive_samples.append(record)
		print("SAMPLE ",JSON.stringify(record))
		if not stats.is_empty():
			stats_history.append({"tick":ticks,"surface":id,"speed":speed(),"stats":stats})
	if id not in mid_frames:
		var middle:Array[float]=[110.0,40.0,-40.0,-100.0]
		if p.z<=middle[id]:
			mid_frames[id]=ticks
			print("CAPTURE_TARGET ",id," ",ticks," speed=",speed()," wheels=",wheels)

func wait_ticks(n:int,record:bool=true)->void:
	for i in range(n):
		await physics_frame
		await process_frame
		ticks+=1
		if record:sample()

func output_path(name:String)->String:
	var args:=OS.get_cmdline_user_args()
	if args.size()>0:return args[0]
	return "user://"+name

func count_array(item:Variant)->bool:
	return typeof(item)==TYPE_ARRAY or typeof(item)==TYPE_PACKED_INT32_ARRAY or typeof(item)==TYPE_PACKED_INT64_ARRAY

func capacity_for(item:Variant,i:int)->int:
	if count_array(item):return int(item[i])
	return int(item)

func check_fx(before:Dictionary,after:Dictionary)->void:
	var required:=["marks_active","marks_spawned","particles_active","particles_spawned","particles_peak","mark_capacity","particle_capacity"]
	var complete:bool=true
	for k in required:
		if not after.has(k):complete=false
	check(complete,"FX exposes all bounded-pool metrics",after.keys())
	if not complete:return
	var peak_ok:bool=true
	var active_ok:bool=true
	var spawn_ok:bool=true
	for i in range(4):
		var mcap:int=capacity_for(after.mark_capacity,i)
		var pcap:int=capacity_for(after.particle_capacity,i)
		peak_ok=peak_ok and int(after.particles_peak[i])<=pcap
		for row in stats_history:
			var st:Dictionary=row.stats
			active_ok=active_ok and int(st.marks_active[i])<=mcap and int(st.particles_active[i])<=pcap
			spawn_ok=spawn_ok and int(st.marks_spawned[i])<=int(after.marks_spawned[i]) and int(st.particles_spawned[i])<=int(after.particles_spawned[i])
	check(active_ok and peak_ok,"actual FX pools never exceed capacities",{"mark_capacity":after.mark_capacity,"particle_capacity":after.particle_capacity,"peaks":after.particles_peak})
	check(spawn_ok,"spawn totals monotone upper bound")
	check(int(after.marks_spawned[1])>0 and int(after.marks_spawned[2])>0 and int(after.marks_spawned[3])>0,"actual gravel, snow and mud tracks emitted",after.marks_spawned)
	check(int(after.particles_spawned[0])==0,"ordinary asphalt does not emit loose material",after.particles_spawned[0])
	check(int(after.particles_spawned[1])>0 and int(after.particles_spawned[2])>0 and int(after.particles_spawned[3])>0,"actual gravel/snow/mud particles emitted",after.particles_spawned)
	var inactive:bool=true
	for n in after.particles_active:inactive=inactive and int(n)==0
	check(inactive,"particles decay at stopped vehicle",after.particles_active)

func check_fx_marks()->void:
	if not fx.has_method("debug_marks"):
		check(false,"FX exposes actual submitted mark origins")
		return
	for id in range(4):
		for p in fx.call("debug_marks",id):
			var pos:Vector3=p
			mark_samples+=1
			if int(track.call("surface_at",pos))!=id or absf(pos.y)>.15:
				mark_mismatches+=1
	check(mark_samples>0 and mark_mismatches==0,"retained track origins conform to ground and surface",{"samples":mark_samples,"mismatches":mark_mismatches})

func run()->void:
	root.size=Vector2i(1280,720)
	var packed:PackedScene=load("res://tests/fixtures/flat_pad.tscn")
	scene=packed.instantiate()
	root.add_child(scene)
	current_scene=scene
	await process_frame
	await process_frame
	vehicle=scene.get("vehicle") as CharacterBody3D
	track=scene.get("track") as Node3D
	hud=scene.get("hud") as CanvasLayer
	fx=scene.get("effects") as Node3D
	camera=scene.get("camera") as Camera3D
	check(vehicle!=null and track!=null and hud!=null and fx!=null and camera!=null,"scene exposes real modules")
	if failures:
		quit(1);return
	vehicle.connect("impacted",func(_loss:float):impact_count+=1)
	previous=vehicle.global_position
	await wait_ticks(8)
	check(current_id()==0 and absf(vehicle.global_position.z-138.0)<1.0,"actual asphalt spawn",vehicle.global_position)
	var expected:Array[int]=[0,1,2,3]
	var test_z:Array[float]=[120.,40.,-40.,-120.]
	for i in range(4):
		check(int(track.call("surface_at",Vector3(0,0,test_z[i])))==expected[i],"track lookup at actual coordinates "+str(i))
	# Single gas finger held across all terrain boundaries. No teleport,
	# manual set_controls, transforms, or direct terrain mutation.
	touch(0,"gas",true)
	var seam_points:Array[float]=[80.001,80.0,79.999,.001,0.0,-.001,-79.999,-80.0,-80.001]
	var seam_ids:Array[int]=[0,0,1,1,1,2,2,2,3]
	var seam_ok:=true
	for j in range(seam_points.size()):
		seam_ok=seam_ok and int(track.call("surface_at",Vector3(0,0,seam_points[j])))==seam_ids[j]
	check(seam_ok,"exact ownership at all physical section boundaries")
	var start:=vehicle.global_position
	var gas_tick:=ticks
	var max_ticks:int=2400
	while vehicle.global_position.z>-103.0 and ticks<max_ticks:
		await wait_ticks(1)
		if vehicle.global_position.x<-6.0 or vehicle.global_position.x>6.0:
			check(false,"straight drive unexpectedly departed x corridor",vehicle.global_position)
			break
	touch(0,"gas",false)
	var brake_tick:=ticks
	var before_stop:=speed()
	var stop_z:=vehicle.global_position.z
	touch(1,"brake",true)
	var before_fx:=get_stats()
	await wait_ticks(250)
	touch(1,"brake",false)
	await wait_ticks(180)
	var after_fx:=get_stats()
	var traveled:=start.z-vehicle.global_position.z
	check(zones==expected,"continuous real drive covered all surfaces in order",zones)
	check(full_contacts.size()==4,"all four wheels occupy every section",full_contacts)
	check(boundary_contacts>0,"wheel-level mixed surfaces at actual seams",boundary_contacts)
	check(mid_frames.size()==4,"all mid-section capture targets reached",mid_frames)
	check(hud_names=={0:"Асфальт",1:"Гравий",2:"Снег",3:"Грязь"},"HUD readout matches exact surface names",hud_names)
	check(contact_samples>100 and contact_mismatches==0,"actual wheel contact points agree with surface map",{"samples":contact_samples,"mismatches":contact_mismatches})
	check(observed_invalid==0,"no invalid contact IDs",observed_invalid)
	check(traveled>245.0 and ticks<max_ticks+430,"continuous physical travel (m)",traveled)
	check(max_delta<1.0 and max_floor<0.15,"bounded per-tick displacement/no terrain pass-through",{"max_step":max_delta,"floor_err":max_floor})
	check(max_camera_distance<18.0 and min_camera_back_dot>.05,"stable rear camera",{"distance":max_camera_distance,"rear_dot":min_camera_back_dot})
	check(speed()<.5 and not bool(vehicle.call("is_reverse")) and vehicle.global_position.z>-155.0 and impact_count==0,"brake stops mud drive without gear change/wall assist",{"before":before_stop,"after":speed(),"stop_distance":stop_z-vehicle.global_position.z,"impacts":impact_count,"position":vehicle.global_position})
	print("FX_BEFORE_STOP ",JSON.stringify(before_fx))
	print("FX_AFTER_STOP ",JSON.stringify(after_fx))
	check(not before_fx.is_empty() and not after_fx.is_empty(),"FX counters exposed and sampled")
	if not after_fx.is_empty():
		check_fx(before_fx,after_fx)
	check_fx_marks()
	var output:Dictionary={"zones":zone_data,"capture_ticks":mid_frames,"gas_tick":gas_tick,"brake_tick":brake_tick,"samples":drive_samples,"fx_samples":stats_history,"fx_before_stop":before_fx,"fx_after_stop":after_fx,"checks":checks,"failures":failures}
	var file:=FileAccess.open(output_path("surface-drive.json"),FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(output,"  "))
	print("SNOWLINE_SURFACE_CONTINUOUS ",checks-failures,"/",checks," zone_metrics=",JSON.stringify(zone_data)," ticks=",ticks)
	quit(1 if failures else 0)
