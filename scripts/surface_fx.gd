extends Node3D
## Surface-specific visual feedback. All samples originate at the vehicle's
## actual wheel contacts; this module never changes its physics or rules.
## World-stationary, bounded tread rings and reusable ballistic particle pools.
const ASPHALT:=0
const GRAVEL:=1
const SNOW:=2
const MUD:=3
const WHEELS:=4
const MARK_STEP:=.245
const MARK_LIFE:=24.0
const CLOCK_PERIOD:=64.0
const MAX_CONTACT_JUMP:=3.5
const MARK_HEIGHT:=.011
const MARK_LIMITS:=[360,960,1440]
const PARTICLE_LIMITS:=[Vector3i(55,100,85),Vector3i(110,240,195),Vector3i(165,340,270)]
const MARK_COLORS:=[Color("#151c20"),Color("#706456"),Color("#899ba7"),Color("#49352a")]
const MARK_EDGE_COLORS:=[Color("#232b2d"),Color("#a69d83"),Color("#cad8e0"),Color("#705540")]
const MARK_OPACITY:=[.27,.44,.70,.61]
const MARK_WIDTHS:=[.245,.30,.32,.34]
const PARTICLE_COLORS:=[Color.BLACK,Color("#81725d"),Color("#dce8ed"),Color("#5c4230")]

class MarkRing:
	var multi:MultiMesh
	var material:ShaderMaterial
	var birth:=PackedFloat64Array()
	var points:=PackedVector3Array()
	var frames:Array[Transform3D]=[]
	var next:int=0
	var used:int=0
	var active:int=0
	var spawned:int=0
	var last:=Vector3.ZERO

class Droplet:
	var position:=Vector3.ZERO
	var velocity:=Vector3.ZERO
	var age:=0.0
	var life:=0.0
	var radius:=0.0
	var spin:=0.0
	var phase:=0.0
	var birth:=Vector3.ZERO
	var ground_y:=0.0
	var ground_point:=Vector3.ZERO
	var ground_normal:=Vector3.UP

class BallisticPool:
	var multi:MultiMesh
	var droplets:Array[Droplet]=[]
	var capacity:=0
	var active:=0
	var spawned:=0
	var peak:=0
	var last:=Vector3.ZERO

var vehicle:CharacterBody3D
var track:Node3D
var quality:=1
var _ready_for_drive:=false
var _enabled:=true
var _clock:=0.0
var _expire_accum:=0.0
var _previous:=PackedVector3Array()
var _previous_normals:=PackedVector3Array()
var _previous_valid:=PackedByteArray()
var _particle_ground_checks:=0
var _particle_landings:=0
var _distance_remainder:=PackedFloat32Array()
var _particle_remainder:=PackedFloat32Array()
var _last_ids:=PackedInt32Array()
var _last_signed_speed:=0.0
var _has_history:=false
var _mark_rings:Array[MarkRing]=[]
var _particle_pools:Array[BallisticPool]=[]
var _mark_mesh:PlaneMesh
var _particle_mesh:SphereMesh
var _rng:=RandomNumberGenerator.new()

func setup(car:CharacterBody3D, ground_track:Node3D)->void:
	assert(is_inside_tree(),"SurfaceFX must be added to the tree before setup")
	assert(is_instance_valid(car) and is_instance_valid(ground_track))
	assert(car.has_method("wheel_contacts") and car.has_method("contact_surface_ids"))
	assert(ground_track.has_method("surface_at"))
	vehicle=car
	track=ground_track
	process_physics_priority=100
	_rng.seed=671907
	if not _ready_for_drive:
		# World positions remain fixed even if the owning composition moves.
		top_level=true
		global_transform=Transform3D.IDENTITY
		_make_resources()
		_ready_for_drive=true
	_allocate()
	reset()
	set_physics_process(true)

func _make_resources()->void:
	_mark_mesh=PlaneMesh.new()
	_mark_mesh.size=Vector2.ONE
	_particle_mesh=SphereMesh.new()
	_particle_mesh.radius=.5
	_particle_mesh.height=1.0
	_particle_mesh.radial_segments=6
	_particle_mesh.rings=2
	var shader:=Shader.new()
	shader.code="""
shader_type spatial;
render_mode blend_mix,unshaded,cull_disabled,depth_draw_never;
uniform vec4 ink : source_color;
uniform vec4 shoulder : source_color;
uniform float surface_id = 0.;
uniform float opacity = .75;
uniform float clock_phase = 0.;
varying flat float strength;
varying flat float birth;
varying flat float variation;
void vertex(){
	strength=INSTANCE_CUSTOM.r;
	birth=INSTANCE_CUSTOM.g;
	variation=INSTANCE_CUSTOM.b;
}
void fragment(){
	vec2 p=UV;
	float wobble=.013*sin(p.y*21.+variation*6.28) +
		.009*sin(p.y*47.+variation*15.7);
	float edge=abs(p.x-.5+wobble)*2.;
	float edge_fade=1.-smoothstep(.73+variation*.075,1.,edge);
	float length_fade=smoothstep(0.,.07,p.y)*(1.-smoothstep(.93,1.,p.y));
	// Real tire tread is represented by three offset chevron lug lanes.
	// Gaps show compressed substrate rather than a painted solid rectangle.
	float lane=clamp(floor(p.x*3.),0.,2.);
	float lane_x=fract(p.x*3.);
	float chevron=fract(p.y*3.2+abs(p.x-.5)*.98+lane*.10+variation*.16);
	float lug=(1.-smoothstep(.62,.81,chevron)) *
		smoothstep(.03,.13,lane_x)*(1.-smoothstep(.87,.97,lane_x));
	float shoulder_mask=smoothstep(.73,.91,edge)*(1.-smoothstep(.94,1.,edge));
	float diff=clock_phase-birth;
	float age=(diff<-.5?diff+1.:max(0.,diff))*64.;
	float fade=1.-smoothstep(13.,24.,age);
	// Skids are smeared, less patterned than actual snow/mud impressions.
	float pattern=mix(.37,.92,lug);
	if(surface_id<.5) pattern=mix(.55,.94,lug*.48+.34);
	if(surface_id>1.5 && surface_id<2.5) pattern=mix(.39,.96,lug);
	if(surface_id>2.5) pattern=mix(.42,.93,lug);
	ALBEDO=mix(ink.rgb,shoulder.rgb,shoulder_mask*.42);
	float pressure=.91+.13*variation+.054*sin(p.y*8.+variation*3.4);
	ALPHA=strength*fade*opacity*pattern*edge_fade*pressure*
		mix(.78,1.,length_fade);
}
"""
	for s in range(4):
		var ring:=MarkRing.new()
		var m:=ShaderMaterial.new()
		m.shader=shader
		m.set_shader_parameter("ink",MARK_COLORS[s])
		m.set_shader_parameter("shoulder",MARK_EDGE_COLORS[s])
		m.set_shader_parameter("surface_id",float(s))
		m.set_shader_parameter("opacity",MARK_OPACITY[s])
		ring.material=m
		var mm:=MultiMesh.new();mm.transform_format=MultiMesh.TRANSFORM_3D
		mm.use_colors=false;mm.use_custom_data=true;mm.mesh=_mark_mesh
		ring.multi=mm
		var n:=MultiMeshInstance3D.new()
		n.name=["AsphaltSkids","GravelTreadImpressions","SnowTreadImpressions","MudTreadImpressions"][s]
		n.multimesh=mm;n.material_override=m
		n.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(n)
		_mark_rings.append(ring)
		var pool:=BallisticPool.new()
		var multi:=MultiMesh.new();multi.transform_format=MultiMesh.TRANSFORM_3D
		multi.use_colors=false;multi.mesh=_particle_mesh
		pool.multi=multi
		var mi:=MultiMeshInstance3D.new();mi.name=["NoAsphaltSpray","DisplacedGravel","SnowWheelSpray","MudWheelDroplets"][s]
		mi.multimesh=multi
		mi.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var pm:=StandardMaterial3D.new()
		pm.albedo_color=PARTICLE_COLORS[s]
		pm.roughness=.65 if s==MUD else .93
		pm.metallic_specular=.28 if s==MUD else .12
		mi.material_override=pm
		add_child(mi)
		_particle_pools.append(pool)

func _allocate()->void:
	var budget:int=MARK_LIMITS[quality]
	var particle_budget:Vector3i=PARTICLE_LIMITS[quality]
	for s in range(4):
		var ring:=_mark_rings[s]
		ring.multi.instance_count=budget
		ring.birth.resize(budget);ring.points.resize(budget);ring.frames.resize(budget)
		var pool:=_particle_pools[s]
		pool.capacity=0 if s==ASPHALT else particle_budget[s-1]
		pool.multi.instance_count=pool.capacity
		pool.droplets.clear()
		for i in pool.capacity:pool.droplets.append(Droplet.new())

func set_quality(preset:int)->void:
	var q:=clampi(preset,0,2)
	if q==quality:return
	quality=q
	if _ready_for_drive:
		_allocate()
		reset()

func set_enabled(enabled:bool)->void:
	_enabled=enabled
	_has_history=false
	if not enabled:set_physics_process(false)
	elif _ready_for_drive:set_physics_process(true)

func reset()->void:
	## Called by composition after restart/teleport. Also safe pre-setup.
	_clock=0.;_expire_accum=0.;_has_history=false;_last_signed_speed=0.
	_previous.resize(WHEELS);_previous_normals.resize(WHEELS);_previous_normals.fill(Vector3.UP)
	_previous_valid.resize(WHEELS);_previous_valid.fill(0)
	_particle_ground_checks=0;_particle_landings=0
	_distance_remainder.resize(WHEELS);_distance_remainder.fill(0.)
	_particle_remainder.resize(WHEELS);_particle_remainder.fill(0.)
	_last_ids.resize(WHEELS);_last_ids.fill(-1)
	_rng.seed=671907
	for ring in _mark_rings:
		ring.next=0;ring.used=0;ring.active=0;ring.spawned=0;ring.last=Vector3.ZERO
		ring.birth.fill(-1.0)
		ring.multi.visible_instance_count=0
		ring.material.set_shader_parameter("clock_phase",0.)
	for pool in _particle_pools:
		pool.active=0;pool.spawned=0;pool.peak=0;pool.last=Vector3.ZERO
		pool.multi.visible_instance_count=0

func clear()->void:reset()

func _reseed(contacts:PackedVector3Array,ids:PackedInt32Array,signed:float,normals:PackedVector3Array,valid:PackedByteArray)->void:
	_previous=contacts.duplicate()
	_previous_normals=normals.duplicate();_previous_valid=valid.duplicate()
	_last_ids=ids.duplicate()
	_distance_remainder.fill(0.);_particle_remainder.fill(0.)
	_has_history=true
	_last_signed_speed=signed

func _physics_process(dt:float)->void:
	if not _ready_for_drive or not _enabled or not is_instance_valid(vehicle) or not is_instance_valid(track):return
	if dt<=0.:return
	_clock+=dt
	for ring in _mark_rings:ring.material.set_shader_parameter("clock_phase",fmod(_clock,CLOCK_PERIOD)/CLOCK_PERIOD)
	_update_particles(dt)
	_expire_accum+=dt
	if _expire_accum>=.18:
		_expire_accum=0.
		_expire_marks()
	var contacts:PackedVector3Array=vehicle.wheel_contacts()
	var ids:PackedInt32Array=vehicle.contact_surface_ids()
	var signed:float=vehicle.signed_speed_mps()
	var normals:=PackedVector3Array([Vector3.UP,Vector3.UP,Vector3.UP,Vector3.UP])
	var valid:=PackedByteArray([1,1,1,1])
	if vehicle.has_method("wheel_contact_normals"):normals=vehicle.wheel_contact_normals()
	if vehicle.has_method("wheel_contact_valid"):valid=vehicle.wheel_contact_valid()
	if contacts.size()!=WHEELS or ids.size()!=WHEELS or normals.size()!=WHEELS or valid.size()!=WHEELS:
		_has_history=false
		return
	if not _has_history or dt>.22:
		_reseed(contacts,ids,signed,normals,valid)
		return
	var speed:float=vehicle.speed_kmh()/3.6
	var slip:float=absf(vehicle.slip_speed_mps())
	var decel:=maxf(0.,(absf(_last_signed_speed)-absf(signed))/maxf(dt,.001))
	_last_signed_speed=signed
	# An explicit restart, focus jump or spawn adjustment cannot draw a line
	# across the map. The composition should still reset prior marks on restart.
	for i in WHEELS:
		if contacts[i].distance_to(_previous[i])>MAX_CONTACT_JUMP:
			_reseed(contacts,ids,signed,normals,valid)
			return
	if not vehicle.is_on_floor() or speed<.48:
		_reseed(contacts,ids,signed,normals,valid)
		return
	var right:=vehicle.global_basis.x.normalized()
	for i in WHEELS:
		var p:=contacts[i]
		var old:=_previous[i]
		var off:=p-old
		var dist:=off.length() # real three-dimensional tyre path, including grades
		var old_normal:=_previous_normals[i];var normal:=normals[i]
		var was_valid:=_previous_valid[i]
		_previous[i]=p;_previous_normals[i]=normal;_previous_valid[i]=valid[i]
		var current_id:=ids[i]
		var old_id:=_last_ids[i]
		_last_ids[i]=current_id
		if current_id<0 or current_id>3 or dist<.004 or not valid[i] or not was_valid:
			_distance_remainder[i]=0.
			_particle_remainder[i]=0.
			continue
		var direction:=off/dist
		var outward:Vector3=right*signf((p-vehicle.global_position).dot(right))
		outward=(outward-normal*outward.dot(normal)).normalized()
		if outward.length_squared()<.01:outward=direction.cross(normal).normalized()
		# Fixed distance sampling, independent of FPS. Actual trace alignment
		# follows the contact trajectory, including reverse and curved slides.
		var remaining:float=_distance_remainder[i]
		var first:=MARK_STEP-remaining
		var traversed:=first
		while traversed<=dist+.00001:
			var fraction:=clampf(traversed/dist,0.,1.)
			var contact:=old.lerp(p,fraction)
			var mark_normal:=old_normal.lerp(normal,fraction).normalized()
			# Mid-tick transitions query the physical surface at that exact
			# interpolated point, not a single body-center classification.
			var s:=current_id
			if old_id!=current_id:s=int(track.surface_at(contact))
			if s>=0 and s<4:
				var strength:=clampf(.83+slip*.07,.83,1.)
				if s==ASPHALT:
					strength=clampf(maxf((slip-.7)/2.1,(decel-6.5)/6.0),0.,1.)
				if strength>.10:_add_mark(s,contact,direction,strength,mark_normal)
			traversed+=MARK_STEP
		_distance_remainder[i]=fmod(remaining+dist,MARK_STEP)
		# Reset rates on surface transitions; no stored mud emissions appear
		# at an asphalt wheel. The new surface receives actual motion only.
		if current_id!=old_id:_particle_remainder[i]=0.
		if current_id==ASPHALT:continue
		var rate:=0.
		match current_id:
			GRAVEL:rate=1.45
			SNOW:rate=4.25
			MUD:rate=3.65
		rate*=([.46,1.0,1.38][quality])
		rate*=clampf(.57+speed*.055+slip*.12,.55,1.65)
		var count_float:=_particle_remainder[i]+dist*rate
		var count:=mini(floori(count_float),8)
		_particle_remainder[i]=fmod(count_float,1.0)
		for j in count:
			# Randomized origin along this step, classified by actual track.
			var fraction:=_rng.randf()
			var origin:=old.lerp(p,fraction)
			if int(track.surface_at(origin))!=current_id:continue
			var ground_normal:=old_normal.lerp(normal,fraction).normalized()
			_emit_particle(current_id,origin,direction,outward,speed,slip,ground_normal)

func _add_mark(s:int,p:Vector3,direction:Vector3,strength:float,normal:Vector3=Vector3.UP)->void:
	var ring:=_mark_rings[s]
	var i:=ring.next
	var n:=normal.normalized()
	if n.length_squared()<.1:n=Vector3.UP
	var f:Vector3=(direction-n*direction.dot(n)).normalized()
	if f.length_squared()<.1:return
	var w:=n.cross(f).normalized()
	var tr:=Transform3D(Basis(w*float(MARK_WIDTHS[s]),n,f*(MARK_STEP+.018)),p+n*(MARK_HEIGHT+float(s)*.0007))
	ring.multi.set_instance_transform(i,tr)
	ring.multi.set_instance_custom_data(i,Color(strength,fmod(_clock,CLOCK_PERIOD)/CLOCK_PERIOD,_rng.randf(),1.))
	if ring.birth[i]<0.:ring.active+=1
	ring.birth[i]=_clock
	ring.points[i]=tr.origin;ring.frames[i]=tr
	ring.next=(i+1)%ring.multi.instance_count
	ring.used=mini(ring.used+1,ring.multi.instance_count)
	ring.multi.visible_instance_count=ring.used
	ring.spawned+=1
	ring.last=tr.origin

func _expire_marks()->void:
	var phase:=fmod(_clock,CLOCK_PERIOD)/CLOCK_PERIOD
	for ring in _mark_rings:
		ring.material.set_shader_parameter("clock_phase",phase)
		for i in ring.used:
			if ring.birth[i]>=0. and _clock-ring.birth[i]>=MARK_LIFE:
				ring.birth[i]=-1.
				ring.active-=1
				ring.multi.set_instance_custom_data(i,Color(0.,0.,0.,0.))
		if ring.active<=0:
			ring.active=0;ring.used=0;ring.next=0
			ring.multi.visible_instance_count=0

func _emit_particle(s:int,p:Vector3,direction:Vector3,outward:Vector3,speed:float,slip:float,normal:Vector3=Vector3.UP)->void:
	var pool:=_particle_pools[s]
	if pool.active>=pool.capacity:return
	var d:=pool.droplets[pool.active]
	pool.active+=1
	pool.spawned+=1
	pool.peak=maxi(pool.active,pool.peak)
	d.age=0.
	d.phase=_rng.randf_range(0.,TAU)
	d.spin=_rng.randf_range(-9.,9.)
	d.ground_y=p.y;d.ground_point=p;d.ground_normal=normal.normalized()
	if d.ground_normal.y<.30:d.ground_normal=Vector3.UP
	var tangent_out:Vector3=(outward-d.ground_normal*outward.dot(d.ground_normal)).normalized()
	d.position=p+d.ground_normal*_rng.randf_range(.045,.10)+tangent_out*_rng.randf_range(.025,.115)
	d.birth=d.position
	pool.last=d.position
	var push:=clampf(speed*.19+slip*.21,.65,5.6)
	var lateral:=clampf(.55+speed*.065+slip*.28,.65,4.0)
	if s==SNOW:
		d.radius=_rng.randf_range(.025,.067)
		if d.phase>5.93:d.radius*=1.27 # rare larger snow clump
		d.life=_rng.randf_range(.42,.88)
		d.velocity=-direction*push*_rng.randf_range(.6,1.3)+outward*lateral*_rng.randf_range(.60,1.25)+Vector3.UP*_rng.randf_range(1.35,3.20)
	elif s==MUD:
		d.radius=_rng.randf_range(.017,.045)
		if d.phase>6.03:d.radius*=1.36 # occasional heavy drop
		d.life=_rng.randf_range(.35,.75)
		d.velocity=-direction*push*_rng.randf_range(.75,1.6)+outward*lateral*_rng.randf_range(.65,1.55)+Vector3.UP*_rng.randf_range(1.35,2.90)
	else:
		d.radius=_rng.randf_range(.014,.035)
		if d.phase>6.00:d.radius*=1.32 # rare larger grit
		d.life=_rng.randf_range(.18,.55)
		d.velocity=-direction*push*_rng.randf_range(.4,.85)+outward*lateral*_rng.randf_range(.48,.82)+Vector3.UP*_rng.randf_range(.55,1.6)

func _particle_hits_terrain(d:Droplet)->bool:
	if d.age<=.05:return false
	# Cheap continuous contact-plane estimate, then a real ground collision
	# query only near landing. On a downhill section origin Y would erase
	# drops floating in mid-air; uphill it would let them sink underground.
	var delta:=d.position-d.ground_point
	var h:float=d.ground_point.y-(d.ground_normal.x*delta.x+d.ground_normal.z*delta.z)/maxf(d.ground_normal.y,.30)
	if d.position.y>h+d.radius+.17:return false
	_particle_ground_checks+=1
	var q:=PhysicsRayQueryParameters3D.create(Vector3(d.position.x,h+.65,d.position.z),Vector3(d.position.x,h-.65,d.position.z),1)
	var hit:=get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty() and float(hit.normal.y)>.30:
		h=hit.position.y
	elif track.has_method("height_at"):
		var reported:=float(track.height_at(d.position))
		if is_finite(reported):h=reported
	var landed:=d.position.y<=h+d.radius*.68+.004
	if landed:_particle_landings+=1
	return landed

func _update_particles(dt:float)->void:
	for s in range(1,4):
		var pool:=_particle_pools[s]
		var i:=0
		var resistance:=1.7 if s==SNOW else (.40 if s==MUD else .63)
		var drag:=exp(-resistance*dt)
		while i<pool.active:
			var d:=pool.droplets[i]
			d.age+=dt
			d.velocity*=drag
			d.velocity.y-=9.81*dt
			d.position+=d.velocity*dt
			if d.age>=d.life or _particle_hits_terrain(d):
				pool.active-=1
				pool.droplets[i]=pool.droplets[pool.active]
				pool.droplets[pool.active]=d
				continue
			var size:=d.radius*2.0*(1.-.42*smoothstep(.68,1.,d.age/d.life))
			var b:=Basis(Vector3(.3,.7,.65).normalized(),d.phase+d.spin*d.age)
			if s==MUD:
				var a:=d.velocity.normalized()
				if a.length_squared()>.1:
					var r:=Vector3.UP.cross(a)
					if r.length_squared()<.01:r=Vector3.RIGHT.cross(a)
					r=r.normalized()
					b=Basis(r,a,r.cross(a).normalized())
				var elongation:=1.25+.64*absf(sin(d.phase))
				b=b.scaled_local(Vector3(size*.78,size*elongation,size*.82))
			else:
				var squash:=.63+.30*absf(sin(d.phase*1.7))
				b=b.scaled_local(Vector3(size*(.85+.24*absf(cos(d.phase))),size*squash,size*(.72+.32*absf(sin(d.phase)))))
			pool.multi.set_instance_transform(i,Transform3D(b,d.position))
			i+=1
		pool.multi.visible_instance_count=pool.active

func debug_marks(surface:int)->Array[Vector3]:
	var out:Array[Vector3]=[]
	if surface<0 or surface>=_mark_rings.size():return out
	var r:=_mark_rings[surface]
	for i in r.used:
		if r.birth[i]>=0.:out.append(r.points[i])
	return out

func debug_mark_transforms(surface:int)->Array[Transform3D]:
	# CPU copies of exact submitted MultiMesh poses, since the headless
	# dummy rendering server cannot read actual instance buffers back.
	var out:Array[Transform3D]=[]
	if surface<0 or surface>=_mark_rings.size():return out
	var ring:=_mark_rings[surface]
	for i in ring.used:
		if ring.birth[i]>=0.:out.append(ring.frames[i])
	return out

func debug_particles(surface:int)->Array[Vector3]:
	var out:Array[Vector3]=[]
	if surface<0 or surface>=_particle_pools.size():return out
	var p:=_particle_pools[surface]
	for i in p.active:out.append(p.droplets[i].position)
	return out

func stats()->Dictionary:
	var result:Dictionary={"particle_ground_checks":_particle_ground_checks,"particle_landings":_particle_landings,"marks_active":[],"marks_spawned":[],"particles_active":[],"particles_spawned":[],"particles_peak":[],"mark_capacity":[],"particle_capacity":[],"last_mark_world":[],"last_particle_origin":[]}
	for i in _mark_rings.size():
		var ring:=_mark_rings[i]
		var pool:=_particle_pools[i]
		result.marks_active.append(ring.active)
		result.marks_spawned.append(ring.spawned)
		result.particles_active.append(pool.active)
		result.particles_spawned.append(pool.spawned)
		result.particles_peak.append(pool.peak)
		result.mark_capacity.append(ring.multi.instance_count)
		result.particle_capacity.append(pool.capacity)
		result.last_mark_world.append(ring.last)
		result.last_particle_origin.append(pool.last)
	return result
