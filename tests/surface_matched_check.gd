extends SceneTree
## Same-control tests in each physical surface, driven between sections;
## no manual pose, speed, coefficients, or effects changes.
var main:Node
var v:CharacterBody3D
var hud:CanvasLayer
var fx:Node3D
var checks:int=0
var fails:int=0
var ticks:int=0
var results:Array[Dictionary]=[]
var previous:Vector3
var max_step:float=0.0

func _initialize()->void:call_deferred("test")
func gate(ok:bool,n:String,m:Variant=null)->void:
	checks+=1;if not ok:fails+=1
	print("CHECK ","PASS" if ok else "FAIL"," ",n," ",m)
func event(i:int,a:String,down:bool)->void:
	var rect:Rect2=hud.get("_rects")[a]
	var e:=InputEventScreenTouch.new()
	e.index=i;e.position=rect.get_center();e.pressed=down
	Input.parse_input_event(e);Input.flush_buffered_events()
func speed()->float:return float(v.call("speed_kmh"))
func ids()->PackedInt32Array:return v.call("contact_surface_ids")
func step(n:int)->void:
	for i in range(n):
		await physics_frame;await process_frame;ticks+=1
		max_step=maxf(max_step,previous.distance_to(v.global_position));previous=v.global_position
func stop()->void:
	event(0,"gas",false);event(1,"brake",true)
	var n:=0
	while speed()>.1 and n<240:
		await step(1);n+=1
	await step(6);event(1,"brake",false)
func go_to(target:float)->void:
	# Approach 12m inside each next section at <=30km/h; brake before
	# the marked test point. Actual movement only, same gas button.
	event(0,"gas",true)
	var on:=true
	var count:=0
	while v.global_position.z>target and count<2400:
		if speed()>30. and on:
			event(0,"gas",false);on=false
		elif speed()<24. and not on:
			event(0,"gas",true);on=true
		await step(1);count+=1
	event(0,"gas",false)
	await stop()
func test()->void:
	root.size=Vector2i(1280,720)
	main=(load("res://tests/fixtures/flat_pad.tscn") as PackedScene).instantiate()
	root.add_child(main);current_scene=main
	await process_frame;await process_frame
	v=main.get("vehicle");hud=main.get("hud");fx=main.get("effects")
	previous=v.global_position
	await step(8)
	var targets:Array[float]=[138.0,64.0,-16.0,-96.0]
	for i in range(4):
		if i>0:await go_to(targets[i])
		await step(35)
		var cs:=ids();var full:bool=(cs==PackedInt32Array([i,i,i,i]))
		gate(full and speed()<.2,"matched launch stationary, all wheels surface "+str(i),{"z":v.global_position.z,"ids":cs,"speed":speed()})
		if not full:
			quit(1);return
		var p:=v.global_position
		event(0,"gas",true);await step(60);event(0,"gas",false)
		var launch_speed:=speed()
		var launch_dist:=p.z-v.global_position.z
		await stop()
		# Equal initial target speed: accelerate to ~12km/h, then use
		# identical 8 ticks of brake (before any clip-to-zero).
		event(0,"gas",true);var n:=0
		while speed()<12.0 and n<240:
			await step(1);n+=1
		event(0,"gas",false)
		var b0:=speed()
		event(1,"brake",true);await step(8)
		var b1:=speed()
		var slope:float=(b0-b1)/3.6/(8.0/60.0)
		event(1,"brake",false)
		await stop()
		var data:Dictionary={"id":i,"launch_speed":launch_speed,"launch_distance":launch_dist,"brake_initial":b0,"brake_after_8":b1,"brake_decel_mps2":slope,"position":str(v.global_position),"coeff":v.call("surface_coefficients")}
		results.append(data)
		print("MATCHED ",JSON.stringify(data))
		gate(ids()==PackedInt32Array([i,i,i,i]),"matched trial remains on selected section "+str(i),ids())
	gate(results[0].launch_speed>results[1].launch_speed and results[1].launch_speed>results[2].launch_speed and results[2].launch_speed>results[3].launch_speed,"same one-second gas produces asphalt>gravel>snow>mud",results.map(func(r):return r.launch_speed))
	gate(results[0].brake_decel_mps2>results[1].brake_decel_mps2 and results[1].brake_decel_mps2>results[3].brake_decel_mps2 and results[3].brake_decel_mps2>results[2].brake_decel_mps2,"near-identical 12km/h brake demonstrates snow weakest",results.map(func(r):return r.brake_decel_mps2))
	gate(max_step<1.0,"no frame position jumps",max_step)
	var args:=OS.get_cmdline_user_args()
	var out:String=args[0] if args.size()>0 else "user://matched-drive.json"
	var f:=FileAccess.open(out,FileAccess.WRITE)
	if f:f.store_string(JSON.stringify({"checks":checks,"failures":fails,"results":results}, "  "))
	print("SNOWLINE_MATCHED_SURFACES ",checks-fails,"/",checks," ticks ",ticks)
	quit(1 if fails else 0)
