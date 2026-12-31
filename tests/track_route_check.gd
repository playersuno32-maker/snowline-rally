extends SceneTree
func _initialize()->void:call_deferred("run")
func run()->void:
	var started:=Time.get_ticks_msec()
	var t:=load("res://scripts/track.gd").new() as Node3D
	root.add_child(t)
	await physics_frame;await physics_frame
	var length:=0.;var max_grade:=0.;var max_curvature:=0.
	for i in range(t.path_points.size()-1):
		var a:Vector3=t.path_points[i];var b:Vector3=t.path_points[i+1]
		if t.path_distances[i]>=0. and t.path_distances[i+1]<=1000.:
			length+=a.distance_to(b)
			max_grade=maxf(max_grade,absf(b.y-a.y)/Vector2(b.x-a.x,b.z-a.z).length())
			if i>0:
				var c:Vector3=t.path_points[i-1]
				var f0:=Vector2(a.x-c.x,a.z-c.z).normalized()
				var f1:=Vector2(b.x-a.x,b.z-a.z).normalized()
				var seglen:=.5*(Vector2(a.x-c.x,a.z-c.z).length()+Vector2(b.x-a.x,b.z-a.z).length())
				max_curvature=maxf(max_curvature,absf(f0.angle_to(f1))/maxf(.00001,seglen))
	var rays:=0;var misses:=0;var max_height_error:=0.;var max_center_error:=0.;var bad_surface:=0
	var rng:=RandomNumberGenerator.new();rng.seed=91291
	var space:=t.get_world_3d().direct_space_state
	for i in 1000:
		var s:=rng.randf_range(-14.,1033.)
		var p:Vector3=t.center_at(s)
		var r:Vector3=t._right_at(s)
		var lateral:=rng.randf_range(-6.9,6.9)
		p+=r*lateral
		var expected:float=t.height_at(p)
		var hit:=space.intersect_ray(PhysicsRayQueryParameters3D.create(p+Vector3.UP*3.,p-Vector3.UP*3.,1))
		rays+=1
		if hit.is_empty():misses+=1;continue
		max_height_error=maxf(max_height_error,absf(hit.position.y-expected))
		if absf(lateral)<.12:max_center_error=maxf(max_center_error,absf(hit.position.y-p.y))
		if absf(s-240.)>2. and absf(s-500.)>2. and absf(s-750.)>2.:
			var type:int=0 if s<240. else 1 if s<500. else 2 if s<750. else 3
			if t.surface_at(p)!=type:bad_surface+=1
	var seam_error:=0.;var seam_ids_bad:=0
	for s in [240.,500.,750.]:
		for q in [-6.6,0.,6.6]:
			var p:Vector3=t.center_at(s)+t._right_at(s)*q
			var f:Vector3=t._forward_at(s)
			var a:=p-f*.025;var b:=p+f*.025
			if t.surface_at(b)-t.surface_at(a)!=1:seam_ids_bad+=1
			var hit:=space.intersect_ray(PhysicsRayQueryParameters3D.create(p+Vector3.UP*2.,p-Vector3.UP*2.,1))
			if hit.is_empty():misses+=1
			else:seam_error=maxf(seam_error,absf(hit.position.y-t.height_at(p)))
	var walls_hit:=0
	for s in [0.,120.,240.,377.,500.,625.,750.,875.,990.,1020.]:
		var p:Vector3=t.center_at(s)+Vector3.UP*.31
		var r:Vector3=t._right_at(s)
		for side in [-1.,1.]:
			var hit:=space.intersect_ray(PhysicsRayQueryParameters3D.create(p,p+r*side*12.,1))
			if not hit.is_empty() and hit.collider.name.begins_with("ContinuousBarrier"):walls_hit+=1
	t.reset_progress()
	var init:Dictionary=t.advance(t.spawn_transform().origin,t.spawn_transform().origin)
	assert(init.passed==0 and init.total==7 and init.progress_m==0. and not init.finish_crossed)
	# Cannot skip required gate by teleport, pass reversed, or outside road.
	var g:float=t.GATES[0]
	var p:Vector3=t.center_at(g)
	var f:Vector3=t._forward_at(g);var r:Vector3=t._right_at(g)
	assert(t.advance(p+f,p-f).passed==0)
	assert(t.advance(p-f+r*11.,p+f+r*11.).passed==0)
	assert(t.advance(t.center_at(110.),t.center_at(145.)).passed==0)
	assert(t.advance(t.center_at(239.),t.center_at(241.)).passed==0)
	var invalid_finish:Dictionary=t.advance(t.center_at(999.),t.center_at(1001.))
	assert(invalid_finish.finish_crossed and not invalid_finish.all_checkpoints)
	for i in t.GATES.size():
		var s:float=t.GATES[i]
		var result:Dictionary=t.advance(t.center_at(s-1.),t.center_at(s+1.))
		assert(result.passed==i+1)
	var finish:Dictionary=t.advance(t.center_at(999.),t.center_at(1001.))
	assert(finish.finish_crossed and finish.all_checkpoints)
	var bay:Dictionary=t.advance(t.center_at(1004.),t.center_at(1005.))
	assert(bay.inside_finish and bay.all_checkpoints and not bay.finish_crossed)
	assert(not t.advance(t.center_at(1000.),t.center_at(1002.)).inside_finish)
	assert(not t.advance(t.center_at(1010.)+t._right_at(1010.)*7.2,t.center_at(1011.)+t._right_at(1011.)*7.2).inside_finish)
	t.reset_progress()
	assert(t.advance(t.center_at(0.),t.center_at(0.)).passed==0)
	print("S4_ROUTE_QA measured=",length," reported=",t.length_m()," max_grade=",max_grade," radius_min=",1./maxf(max_curvature,.000001)," rays=",rays," misses=",misses," actual_height_delta=",max_height_error," center_height_delta=",max_center_error," seam_error=",seam_error," seam_ids_bad=",seam_ids_bad," bad_surface=",bad_surface," walls_hit=",walls_hit," build_qa_ms=",Time.get_ticks_msec()-started," gate_order/regression PASS")
	if absf(length-1000.)>.002 or max_grade>.05 or max_curvature>.025 or misses!=0 or max_height_error>.003 or seam_error>.003 or seam_ids_bad!=0 or bad_surface!=0 or walls_hit!=20:
		quit(2);return
	print("S4_ROUTE_QA PASS")
	quit()
