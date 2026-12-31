extends SceneTree
## Portable end-to-end acceptance for production main.tscn.
## All game actions flow via actual InputEventScreenTouch/InputEventKey.
## No transform/velocity overrides, skip helpers, or direct main commands.
var main: Node
var vehicle: CharacterBody3D
var track: Node3D
var hud: CanvasLayer
var camera: Camera3D
var checks:int=0
var failures:int=0
var sim_tick:int=0
var held:Dictionary={}
var steer_accum:float=0.0
var steer_sign:int=0
var metrics:Array[Dictionary]=[]
var impacts:int=0
var largest_impact:float=0.0
var length_m:float=0.0
var failure_report:Array[String]=[]

func _initialize()->void:
	call_deferred("test")

func gate(ok:bool,label:String,detail:Variant=null)->void:
	checks+=1
	if not ok:
		failures+=1
		failure_report.append(label)
	print("CHECK ","PASS" if ok else "FAIL"," ",label," ",detail)

func state()->String:
	return str(main.get("state"))
func elapsed()->float:
	return float(main.get("elapsed"))
func cargo()->float:
	return float(main.get("cargo"))
func count_passed()->int:
	return int(main.get("passed"))
func mode()->String:
	return str(main.get("mode"))
func speed()->float:
	return float(vehicle.call("speed_kmh"))
func snap()->Dictionary:
	return main.call("get_snapshot")
func distance()->float:
	return float(track.call("distance_at",vehicle.global_position))
func center(s:float)->Vector3:
	return track.call("center_at",s)

func tick(n:int=1)->void:
	for i in range(n):
		await physics_frame
		await process_frame
		sim_tick+=1

func key(code:Key,down:bool)->void:
	if bool(held.get(code,false))==down:return
	if down:held[code]=true
	else:held.erase(code)
	var e:=InputEventKey.new()
	e.keycode=code;e.physical_keycode=code;e.pressed=down
	Input.parse_input_event(e);Input.flush_buffered_events()

func release_all()->void:
	for code in held.keys():
		key(code,false)
	held.clear()
	steer_accum=0.0;steer_sign=0

func ui_action(action:String)->void:
	release_all()
	var rects:Dictionary=hud.get("_action_rects")
	if not rects.has(action):
		gate(false,"UI action exists: "+action,rects.keys())
		return
	var r:Rect2=rects[action]
	var touch:=InputEventScreenTouch.new()
	touch.position=r.get_center();touch.index=21;touch.pressed=true
	Input.parse_input_event(touch);Input.flush_buffered_events()
	await tick(1)
	touch=InputEventScreenTouch.new()
	touch.position=r.get_center();touch.index=21;touch.pressed=false
	Input.parse_input_event(touch);Input.flush_buffered_events()
	await tick(2)

func drive_touch(action:String,down:bool,index:int)->void:
	var rects:Dictionary=hud.get("_rects")
	if not rects.has(action):return
	var r:Rect2=rects[action]
	var e:=InputEventScreenTouch.new();e.index=index;e.position=r.get_center();e.pressed=down
	Input.parse_input_event(e);Input.flush_buffered_events()

func bind_scene()->bool:
	var packed:PackedScene=load("res://scenes/main.tscn")
	main=packed.instantiate()
	root.add_child(main);current_scene=main
	await tick(4)
	vehicle=main.get("vehicle") as CharacterBody3D
	track=main.get("track") as Node3D
	hud=main.get("hud") as CanvasLayer
	camera=main.get("camera") as Camera3D
	if vehicle==null or track==null or hud==null or camera==null:
		gate(false,"actual production composition present")
		return false
	vehicle.connect("impacted",func(loss:float):
		impacts+=1
		largest_impact=maxf(largest_impact,loss))
	length_m=float(track.call("length_m"))
	return true

func wait_running()->bool:
	var n:int=0
	while state()=="countdown" and n<220:
		await tick(1);n+=1
	return state()=="running"

func steer_to(s:float)->void:
	var mps:float=speed()/3.6
	var lookahead:float=clampf(7.0+mps*.72,7.5,24.0)
	var target:Vector3=center(minf(s+lookahead,1032.0))
	var vec:Vector3=target-vehicle.global_position
	var desired:=Vector3(vec.x,0.0,vec.z)
	if desired.length_squared()<.0001:
		key(KEY_A,false);key(KEY_D,false);return
	desired=desired.normalized()
	var fwd3:Vector3=-vehicle.global_basis.z
	var fwd:=Vector3(fwd3.x,0.0,fwd3.z).normalized()
	var error:float=atan2(fwd.cross(desired).dot(Vector3.UP),clampf(fwd.dot(desired),-1.0,1.0))
	# The HUD steering is binary. Pulse-density modulation passes ONLY
	# ordinary discrete A/D events, letting actual vehicle smoothing
	# generate intermediate wheel angles. No analog API or motion patch.
	var demand:float=clampf(-error*1.65,-1.0,1.0)
	if absf(error)<.005:demand=0.0
	var sign_now:int=signi(roundi(demand*1000.0))
	if sign_now!=steer_sign:
		steer_accum=0.0
		steer_sign=sign_now
	steer_accum+=absf(demand)
	var pulse:bool=steer_accum>=1.0
	if pulse:steer_accum-=1.0
	key(KEY_A,pulse and steer_sign<0)
	key(KEY_D,pulse and steer_sign>0)

func target_speed(s:float,delivery:bool,slow:bool)->float:
	var id:int=int(vehicle.call("current_surface_id"))
	var table:Array[float]=[62.,52.,40.,38.]
	var target:float=table[clampi(id,0,3)]
	if delivery:target*=.85
	if slow:target*=.73
	# Controlled deceleration into the cargo stop bay. The actual
	# delivery finish requires crossing the line while moving, then
	# stopping inside s1003..1032. We aim at s1012 with >7m margin.
	if delivery and s>length_m-35.0:
		target=minf(target,20.)
	if delivery and s>length_m-6.0:
		target=minf(target,12.)
	return target

func drive_route(delivery:bool,slow:bool=false)->Dictionary:
	var started_at:=elapsed()
	var start:=vehicle.global_position
	var prev:=start
	var max_step:float=0.0
	var travelled:float=0.0
	var max_cross:float=0.0
	var last_gate:int=count_passed()
	var visited:Array[int]=[]
	var gate_history:Array[int]=[]
	var observed_crossing_while_moving:bool=false
	var start_impact_count:=impacts
	var iterations:int=0
	var stalled:int=0
	var next_progress_report:float=0.0
	var highest_s:float=distance()
	while state()=="running" and iterations<16000:
		var s:=distance()
		var sid:int=int(vehicle.call("current_surface_id"))
		if sid not in visited:visited.append(sid)
		var target:=target_speed(s,delivery,slow)
		var braking:bool=false
		# Hold the actual pedal until close to a controlled target speed.
		if delivery and s>1011.5:
			braking=true
			key(KEY_W,false);key(KEY_S,true);key(KEY_A,false);key(KEY_D,false)
		else:
			var sp:=speed()
			if sp>target+1.4:braking=true
			key(KEY_S,braking)
			key(KEY_W,not braking and sp<target-.6)
			steer_to(s)
		await tick(1)
		iterations+=1
		var p:=vehicle.global_position
		var d:=p.distance_to(prev)
		travelled+=d
		max_step=maxf(max_step,d)
		prev=p
		var now_s:=distance()
		var c:=center(now_s)
		var lat:=Vector2(p.x-c.x,p.z-c.z).length()
		max_cross=maxf(max_cross,lat)
		highest_s=maxf(highest_s,now_s)
		if now_s>length_m+.2 and speed()>2.0 and state()=="running":
			observed_crossing_while_moving=true
		if count_passed()!=last_gate:
			last_gate=count_passed()
			gate_history.append(last_gate)
			print("GATE ",mode()," passed=",last_gate," s=",now_s," t=",elapsed())
		if now_s>=next_progress_report:
			print("DRIVE ",mode()," s=",now_s," speed=",speed()," lateral=",lat," t=",elapsed()," cargo=",cargo()," ticks=",iterations)
			next_progress_report+=50.
		if not p.is_finite() or not vehicle.global_basis.is_finite() or not camera.global_transform.is_finite() or not is_finite(elapsed()):
			gate(false,"finite actual drive state")
			break
		if speed()<1.0 and now_s<length_m+2.0:
			stalled+=1
			if stalled%60==0:
				var collisions:Array[Dictionary]=[]
				for i in vehicle.get_slide_collision_count():
					var hit:=vehicle.get_slide_collision(i)
					var collider:Object=hit.get_collider()
					collisions.append({"normal":str(hit.get_normal()),"position":str(hit.get_position()),"collider":str(collider),"remainder":str(hit.get_remainder()),"depth":hit.get_depth()})
				print("STALL_DIAG ",JSON.stringify({"stalled":stalled,"velocity":str(vehicle.velocity),"floor":vehicle.is_on_floor(),"floor_normal":str(vehicle.get_floor_normal()),"center":str(center(now_s)),"p":str(p),"collisions":collisions}))
			if stalled>300:
				print("STALLED ",mode()," ",p," s=",now_s," heading=",vehicle.rotation.y," controls=",hud.call("sample_input"))
				break
		else:stalled=0
	release_all()
	var result:=snap()
	var report:Dictionary={"mode":mode(),"slow":slow,"result":result,"elapsed":elapsed(),"start_time":started_at,"actual_travel_m":travelled,"highest_progress_m":highest_s,"max_step":max_step,"max_lateral":max_cross,"gates":gate_history,"visited_surfaces":visited,"ticks":iterations,"impacts":impacts-start_impact_count,"cargo":cargo(),"stop_s":distance(),"stop_speed":speed(),"delivery_crossed_moving":observed_crossing_while_moving}
	metrics.append(report)
	print("ROUTE_RESULT ",JSON.stringify(report))
	gate(state()=="result" and bool(main.get("success")),mode()+" actual successful finish",{"snapshot":result,"position":vehicle.global_position,"progress":distance(),"speed":speed()})
	gate(last_gate==7 and gate_history==[1,2,3,4,5,6,7],mode()+" all actual ordered gates",gate_history)
	gate(travelled>=length_m and travelled<length_m+180. and max_step<1.5,mode()+" physical continuous travel",{"distance":travelled,"max_step":max_step})
	gate(visited==[0,1,2,3],mode()+" physically traverses all four surfaces",visited)
	gate(elapsed()>20.0 and absf(elapsed()-started_at-iterations/60.0)<.20,mode()+" timer corresponds to active simulation ticks",{"elapsed":elapsed(),"iterations":iterations})
	gate(max_cross<7.1,mode()+" stays inside route walls",max_cross)
	if delivery:
		gate(observed_crossing_while_moving, "delivery crossing while moving does not finish")
		gate(distance()>=1003.0 and distance()<=1032.0 and speed()<1.0 and cargo()>0.0, "delivery actually stops in bay with surviving cargo",{"s":distance(),"speed":speed(),"cargo":cargo()})
	var final_time:=elapsed()
	var final_position:=vehicle.global_position
	await tick(90)
	gate(is_equal_approx(elapsed(),final_time) and vehicle.global_position.is_equal_approx(final_position),mode()+" result freezes clock and vehicle")
	return report

func read_save()->Object:
	var script:Script=load("res://scripts/save.gd")
	var storage:Object=script.new()
	storage.call("load_records")
	return storage

func test()->void:
	root.size=Vector2i(1280,720)
	# Refuse to overwrite a real player's records. Run in isolated XDG
	# profile with empty save, or explicit fresh project user:// storage.
	if FileAccess.file_exists("user://snowline_records.cfg"):
		gate(false,"fresh isolated records required; refusing to overwrite")
		quit(1);return
	if not await bind_scene():quit(1);return
	gate(state()=="menu","actual launch enters mode menu",snap())
	gate(length_m>=800.0 and length_m<=1200.0,"measured route length",length_m)
	var menu_position:=vehicle.global_position
	await tick(90)
	gate(elapsed()==0.0 and vehicle.global_position.is_equal_approx(menu_position),"menu stays idle")
	await ui_action("time_attack")
	gate(state()=="countdown" and mode()=="time_attack","actual touch enters Time Attack countdown",snap())
	var pose:=vehicle.global_position
	drive_touch("gas",true,0)
	await tick(60)
	gate(state()=="countdown" and elapsed()==0.0 and vehicle.global_position.is_equal_approx(pose),"countdown excludes time and blocks held gas")
	drive_touch("gas",false,0)
	gate(await wait_running(),"countdown transitions into running")
	key(KEY_W,true)
	await tick(90)
	gate(distance()>2.0 and elapsed()>1.0,"first actual drive moves and timer runs",{"s":distance(),"t":elapsed()})
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await tick(4)
	var t_pause:=elapsed()
	var p_pause:=vehicle.global_position
	gate(state()=="paused","actual focus loss pauses run",snap())
	await tick(90)
	gate(elapsed()==t_pause and vehicle.global_position.is_equal_approx(p_pause),"paused timer and actual movement freeze")
	var input:Dictionary=hud.call("sample_input")
	gate(float(input.get("throttle",1.0))==0.0 and float(input.get("steering",1.0))==0.0,"focus loss cleans held controls")
	await ui_action("resume")
	gate(state()=="running","explicit touch resumes")
	await ui_action("restart")
	gate(state()=="countdown" and elapsed()==0.0 and count_passed()==0 and speed()<.1,"actual restart resets clock, speed and gates",snap())
	gate(not FileAccess.file_exists("user://snowline_records.cfg"),"abandoned run created no record")
	gate(await wait_running(),"second countdown completes")
	var ta:=await drive_route(false)
	if not bool(main.get("success")):quit(1);return
	var ta_time:float=ta.elapsed
	var saved:=read_save()
	gate(is_equal_approx(float(saved.call("best_time","time_attack")),ta_time) and float(saved.call("best_time","delivery"))==0.0,"real Time Attack saved separately",{"ta":saved.call("best_time","time_attack"),"del":saved.call("best_time","delivery")})
	await ui_action("menu")
	gate(state()=="menu","actual result menu action")
	await ui_action("delivery")
	gate(state()=="countdown" and mode()=="delivery" and is_equal_approx(cargo(),100.0),"actual delivery starts with full cargo",snap())
	gate(await wait_running(),"delivery countdown")
	var del:=await drive_route(true)
	if not bool(main.get("success")):quit(1);return
	var del_time:float=del.elapsed
	var del_cargo:float=del.cargo
	saved=read_save()
	gate(is_equal_approx(float(saved.call("best_time","time_attack")),ta_time) and is_equal_approx(float(saved.call("best_time","delivery")),del_time) and is_equal_approx(float(saved.call("best_cargo")),del_cargo),"separate real saved delivery time/cargo",{"ta":saved.call("best_time","time_attack"),"del":saved.call("best_time","delivery"),"cargo":saved.call("best_cargo")})
	await ui_action("menu")
	await ui_action("time_attack")
	gate(await wait_running(),"slower repeat countdown")
	var slower:=await drive_route(false,true)
	gate(float(slower.elapsed)>ta_time and not bool(main.get("new_record")),"actual slower successful repeat does not mark record",{"best":ta_time,"slower":slower.elapsed})
	saved=read_save()
	gate(is_equal_approx(float(saved.call("best_time","time_attack")),ta_time) and is_equal_approx(float(saved.call("best_time","delivery")),del_time),"worse run preserves both records")
	release_all()
	main.queue_free()
	await tick(3)
	gate(await bind_scene(),"re-open production scene")
	saved=read_save()
	gate(state()=="menu" and is_equal_approx(float(saved.call("best_time","time_attack")),ta_time) and is_equal_approx(float(saved.call("best_time","delivery")),del_time) and is_equal_approx(float(saved.call("best_cargo")),del_cargo),"fresh scene / save loader restores both records",snap())
	var args:=OS.get_cmdline_user_args()
	var out:String=args[0] if args.size()>0 else "user://route-qa.json"
	var f:=FileAccess.open(out,FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"checks":checks,"failures":failures,"failed":failure_report,"routes":metrics},"  "))
	print("SNOWLINE_PRODUCTION_ROUTE_QA ",checks-failures,"/",checks," failures=",failure_report)
	quit(1 if failures else 0)
