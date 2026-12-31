extends SceneTree
## Real input-driven cargo impacts on production route. No pose editing.
var main:Node
var car:CharacterBody3D
var hud:CanvasLayer
var held:Dictionary={}
var impacts:Array[float]=[]
var cargo_trace:Array[float]=[]
var checks:int=0
var failures:int=0
func _initialize()->void:call_deferred("run")
func gate(ok:bool,label:String,detail:Variant=null)->void:
	checks+=1;if not ok:failures+=1
	print("CHECK ","PASS" if ok else "FAIL"," ",label," ",detail)
func tick(n:int=1)->void:
	for i in range(n):
		await physics_frame;await process_frame
func key(code:Key,pressed:bool)->void:
	if bool(held.get(code,false))==pressed:return
	if pressed:held[code]=true
	else:held.erase(code)
	var e:=InputEventKey.new();e.keycode=code;e.physical_keycode=code;e.pressed=pressed
	Input.parse_input_event(e);Input.flush_buffered_events()
func release()->void:
	for c in held.keys():key(c,false)
func state()->String:return str(main.get("state"))
func cargo()->float:return float(main.get("cargo"))
func speed()->float:return float(car.call("speed_kmh"))
func run()->void:
	root.size=Vector2i(1280,720)
	if FileAccess.file_exists("user://snowline_records.cfg"):
		gate(false,"fresh isolated save required");quit(1);return
	main=(load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main);current_scene=main
	await tick(4)
	car=main.get("vehicle");hud=main.get("hud")
	car.connect("impacted",func(loss:float):
		impacts.append(loss)
		cargo_trace.append(cargo())
		print("ACTUAL_BARRIER_IMPACT loss=",loss," cargo=",cargo()," p=",car.global_position))
	key(KEY_2,true);await tick(1);key(KEY_2,false)
	await tick(190)
	gate(state()=="running" and cargo()==100.0,"keyboard selects actual Delivery")
	key(KEY_W,true);await tick(200)
	var initial_speed:=speed()
	key(KEY_D,true)
	var n:=0
	while impacts.is_empty() and n<240 and state()=="running":
		await tick(1);n+=1
	key(KEY_D,false);key(KEY_W,false)
	await tick(2)
	print("FIRST_BARRIER_APPROACH speed=",initial_speed," losses=",impacts," cargo=",cargo())
	# Repeated real opposing wall strikes without moving transforms. Each
	# gear selection happens after actual brake, and then full gas.
	var tries=0
	while state()=="running" and tries<40:
		key(KEY_S,true)
		var b=0
		while speed()>=.2 and b<240 and state()=="running":await tick(1);b+=1
		key(KEY_S,false)
		key(KEY_V,true);await tick(1);key(KEY_V,false)
		await tick(4)
		if state()!="running":break
		var before:=impacts.size()
		key(KEY_W,true)
		var travel:=0
		while impacts.size()==before and travel<420 and state()=="running":
			await tick(1);travel+=1
		key(KEY_W,false)
		await tick(3)
		tries+=1
		print("COLLISION_LOOP ",tries," loss_count=",impacts.size()," cargo=",cargo()," speed=",speed()," reverse=",car.call("is_reverse")," state=",state())
	release()
	gate(impacts.size()>0 and cargo()<100.0,"actual driven collision damages cargo",{"losses":impacts,"cargo":cargo()})
	gate(state()=="result" and not bool(main.get("success")) and cargo()<=0.0,"actual destroyed-cargo delivery fails",main.call("get_snapshot"))
	gate(not FileAccess.file_exists("user://snowline_records.cfg"),"failed delivery cannot create record")
	var t:=float(main.get("elapsed"))
	await tick(60)
	gate(is_equal_approx(t,float(main.get("elapsed"))),"failed result freezes timer")
	print("SNOWLINE_COLLISION_QA ",checks-failures,"/",checks," impacts=",impacts," cargo_trace=",cargo_trace)
	quit(1 if failures else 0)
