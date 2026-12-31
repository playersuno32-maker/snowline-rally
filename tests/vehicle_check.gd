extends SceneTree
var car:CharacterBody3D
var world:Node3D
var impacts:=0
var failures:Array[String]=[]
func _initialize()->void:call_deferred("run")
func body(p:Vector3,size:Vector3)->void:
	var b:=StaticBody3D.new();b.collision_layer=1
	var c:=CollisionShape3D.new();var s:=BoxShape3D.new();s.size=size;c.shape=s;b.add_child(c);world.add_child(b);b.position=p
func frames(n:int)->void:
	for i in n:await physics_frame
func check(ok:bool,label:String)->void:
	print("VEHICLE_QA ",label," ",ok)
	if not ok:failures.append(label)
func reset_car()->void:
	car.position=Vector3.ZERO;car.rotation=Vector3.ZERO;car.reset_motion()
	await frames(12)
func run()->void:
	world=Node3D.new();root.add_child(world)
	body(Vector3(0,-.25,0),Vector3(120,.5,120))
	body(Vector3(0,1,-35),Vector3(25,2,.5))
	car=load("res://scripts/vehicle.gd").new()
	world.add_child(car)
	car.impacted.connect(func(_v):impacts+=1)
	await frames(12)
	check(car.is_on_floor() and absf(car.position.y)<.025,"ground pivot and actual floor contact")
	car.set_controls(1.,0.,0.,false,false);await frames(120)
	var drive_speed:float=car.speed_kmh()
	check(drive_speed>28. and car.position.z< -7.,"forward acceleration from stationary")
	car.set_controls(1.,0.,0.,false,true);await frames(6)
	check(not car.is_reverse(),"reject reverse while moving")
	car.set_controls(0.,1.,0.,false,true);await frames(160)
	check(car.speed_kmh()<.5 and car.is_reverse(),"brake stops and explicitly selects reverse")
	car.set_controls(1.,0.,0.,false,true);var oldz:=car.position.z;await frames(100)
	check(car.position.z>oldz+1. and car.signed_speed_mps()< -1.,"reverse actually moves backward")
	car.set_controls(0.,1.,0.,false,true);await frames(100)
	check(car.speed_kmh()<.5 and car.is_reverse(),"brake does not change selected gear")
	await reset_car()
	car.set_controls(1.,0.,0.,false,false);await frames(110)
	car.set_controls(1.,0.,.70,false,false)
	var normal_slip:=0.
	for i in 45:
		await physics_frame
		normal_slip=maxf(normal_slip,absf(car.slip_speed_mps()))
	check(car.rotation.y<-.10 and car.position.x>0.3,"right steering physically changes trajectory")
	await reset_car()
	car.set_controls(1.,0.,0.,false,false);await frames(110)
	car.set_controls(1.,0.,.70,true,false)
	var drift_slip:=0.
	for i in 45:
		await physics_frame
		drift_slip=maxf(drift_slip,absf(car.slip_speed_mps()))
	check(drift_slip>normal_slip*1.35 and drift_slip>1.0,"actual handbrake drift lateral-slip increase")
	await reset_car()
	car.set_controls(1.,0.,0.,false,false);await frames(360)
	check(car.position.z> -33.5 and impacts>0,"solid wall halts actual body and emits collision")
	check(car._visual.wheels.size()==4 and car._visual.steering_pivots.size()==2,"four rotating hubs and two steer hubs")
	var mins:=Vector3.INF;var maxs:=-Vector3.INF;var tris:=0;var count:=0
	for m in car._visual.find_children("*","MeshInstance3D",true,false):
		var mesh:Mesh=m.mesh
		count+=1
		var bb:=mesh.get_aabb()
		for x in [0,1]:
			for y in [0,1]:
				for z in [0,1]:
					var p:Vector3=car.to_local(m.to_global(bb.position+bb.size*Vector3(x,y,z)))
					mins=mins.min(p);maxs=maxs.max(p)
		for surface in mesh.get_surface_count():
			var ar:=mesh.surface_get_arrays(surface)
			tris+=int((ar[Mesh.ARRAY_INDEX].size() if ar[Mesh.ARRAY_INDEX]!=null else ar[Mesh.ARRAY_VERTEX].size())/3)
	print("VEHICLE_METRICS ",JSON.stringify({"kmh":drive_speed,"normal_slip":normal_slip,"handbrake_slip":drift_slip,"impacts":impacts,"visual_aabb_min":str(mins),"visual_aabb_max":str(maxs),"mesh_instances":count,"triangles":tris,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
