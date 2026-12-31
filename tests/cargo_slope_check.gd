extends SceneTree
const GRADE:=.045
class GradeTrack:
	extends Node3D
	var grade:=.045
	func surface_at(_p:Vector3)->int:return 2
	func height_at(p:Vector3)->float:return -grade*p.z
var car:CharacterBody3D
var track:Node3D
var fx:Node3D
var failures:Array[String]=[]
var hit_speeds:PackedFloat32Array=PackedFloat32Array()

func _initialize()->void:call_deferred("run")
func frames(n:int)->void:
	for i in n:await physics_frame
func check(ok:bool,label:String)->void:
	print("S4_VEHICLE_CHECK ",label," ",ok)
	if not ok:failures.append(label)
func run()->void:
	track=GradeTrack.new();root.add_child(track)
	var terrain:=StaticBody3D.new();terrain.collision_layer=1
	var collider:=CollisionShape3D.new();var shape:=BoxShape3D.new()
	shape.size=Vector3(240,.50,240);collider.shape=shape
	terrain.add_child(collider);track.add_child(terrain)
	var basis:=Basis(Vector3.RIGHT,atan(GRADE))
	terrain.transform=Transform3D(basis,basis*Vector3(0,-.25,0))
	car=load("res://scripts/vehicle.gd").new()
	car.set_surface_sampler(Callable(track,"surface_at"))
	car.set_cargo_visible(true)
	root.add_child(car)
	car.impacted.connect(func(speed:float):hit_speeds.append(speed))
	var cargo:Node3D=car._visual.cargo
	check(cargo.is_visible_in_tree() and cargo.find_children("*","MeshInstance3D",true,false).size()==1,"pre-ready delivery sets actual secured cargo mesh visible")
	car.set_cargo_visible(false);check(not cargo.is_visible_in_tree(),"non-delivery hides cargo geometry")
	car.set_cargo_visible(true);car.reset_motion()
	check(cargo.is_visible_in_tree(),"restart preserves chosen delivery visibility")
	fx=load("res://scripts/surface_fx.gd").new()
	root.add_child(fx);fx.setup(car,track)
	await frames(30)
	check(car.is_on_floor(),"initial real grade contact")
	var max_ray_diff:=0.;var max_wheel_visual_diff:=0.;var max_particle_below:=0.
	var grounded_frames:=0
	car.set_controls(1.,0.,0.,false,false)
	for i in 330:
		await physics_frame
		if car.is_on_floor():grounded_frames+=1
		var wc:PackedVector3Array=car.wheel_contacts()
		var valid:PackedByteArray=car.wheel_contact_valid()
		if i>30:
			for j in wc.size():
				if valid[j]:
					max_ray_diff=maxf(max_ray_diff,absf(wc[j].y-track.height_at(wc[j])))
			for spin in car._visual.wheels:
				var wheel:Node3D=spin.get_parent()
				var lowest:Vector3=wheel.global_position-car._visual.global_basis.y.normalized()*.385
				max_wheel_visual_diff=maxf(max_wheel_visual_diff,absf(lowest.y-track.height_at(lowest)))
		for p:Vector3 in fx.debug_particles(2):max_particle_below=maxf(max_particle_below,track.height_at(p)-p.y)
	car.set_controls(0.,1.,0.,false,false)
	await frames(180)
	check(car.position.z< -20. and car.position.y>1.0 and grounded_frames>320,"actual uphill drive no transform/ground loss")
	check(max_ray_diff<.002 and max_wheel_visual_diff<.025,"exact physical ray ground and visual tyre plane alignment")
	check(hit_speeds.is_empty(),"ordinary 4.5% grade never emits cargo impact")
	var fxstats:Dictionary=fx.stats()
	check(int(fxstats.marks_spawned[2])>50 and int(fxstats.particles_spawned[2])>20,"real snowy grade produces marks and particles")
	var max_mark_normal_err:=0.;var max_mark_lift_err:=0.;var checked_marks:=0
	for m:Transform3D in fx.debug_mark_transforms(2):
		max_mark_normal_err=maxf(max_mark_normal_err,1.-m.basis.y.normalized().dot(basis.y))
		max_mark_lift_err=maxf(max_mark_lift_err,absf(m.origin.y-track.height_at(m.origin)-(.011+.0014)/basis.y.y))
		checked_marks+=1
	check(checked_marks>20 and max_mark_normal_err<.001 and max_mark_lift_err<.002,"mark planes follow the actual slope normal and 3D path")
	check(max_particle_below<.003 and int(fxstats.particle_ground_checks)>0 and int(fxstats.particle_landings)>0,"ballistic particle collisions follow physical downhill/uphill terrain height")
	# Real gravity and collision, not signal injection. A small drop must
	# not inflict damage; a genuinely hard 1.4m airborne landing must once.
	car.set_controls(0.,0.,0.,false,false)
	car.position=Vector3(0,.09,0);car.reset_motion()
	await frames(60)
	check(hit_speeds.is_empty(),"short settling drop no cargo damage")
	car.position=Vector3(0,1.4,0);car.reset_motion()
	await frames(100)
	check(hit_speeds.size()==1 and hit_speeds[0]>4.,"real hard vertical airborne landing emits one impact >4m/s")
	fx.reset()
	check(fx.stats().marks_active==[0,0,0,0] and fx.stats().particles_active==[0,0,0,0],"restart clears FX pools")
	print("S4_VEHICLE_METRICS ",JSON.stringify({"grade":GRADE,"grounded_frames":grounded_frames,"max_ray_error_m":max_ray_diff,"max_rendered_wheel_plane_error_m":max_wheel_visual_diff,"max_active_particle_below_m":max_particle_below,"max_mark_normal_error":max_mark_normal_err,"max_mark_lift_error_m":max_mark_lift_err,"checked_marks":checked_marks,"particle_ground_checks":fxstats.particle_ground_checks,"particle_landings":fxstats.particle_landings,"impacts_mps":hit_speeds,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
