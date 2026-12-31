extends Node3D
## Original Snowline SR-4: compact expedition/rally wagon. Metre-scale
## procedural curved body and cut wheel arches, glazing, seats and hardware.
## All geometry generated locally, no external brand/asset or textures.
const RADIUS:=.385
var chassis:Node3D
var cargo:Node3D
var _cargo_visible_requested:=false
var wheels:Array[Node3D]=[]
var steering_pivots:Array[Node3D]=[]
var brake_mat:StandardMaterial3D
var _wheel_angle:=0.
var _roll:=0.
var _pitch:=0.
var _mat:Dictionary={}
var _wheel_mesh:Mesh
var _tread_mesh:Mesh

func _material(color:Color,rough:float,metal:float=0.)->StandardMaterial3D:
	var m:=StandardMaterial3D.new()
	m.albedo_color=color;m.roughness=rough;m.metallic=metal
	m.metallic_specular=.42
	# Temporary flat-stage WebGL/Compatibility workaround: the actual
	# directional shadow map shows severe diagonal self-shadow acne on
	# this car even at higher bias. The car still CASTS its real shadow
	# onto the road; only receiving on these vehicle materials is disabled.
	# Revisit self-shadow bias/proxy before adding shaded scenery/track.
	m.disable_receive_shadows=true
	return m

func _ready()->void:
	_mat.paint=_material(Color("#285b72"),.28,.46)
	_mat.paint.clearcoat_enabled=true;_mat.paint.clearcoat=.78;_mat.paint.clearcoat_roughness=.17
	_mat.roof=_material(Color("#c9d1ca"),.35,.22)
	_mat.black=_material(Color("#1b242a"),.62,.13)
	_mat.trim=_material(Color("#343d40"),.48,.20)
	_mat.metal=_material(Color("#b0bbc0"),.35,.72)
	_mat.rubber=_material(Color("#17191a"),.86)
	_mat.tread=_material(Color("#222326"),.85)
	_mat.orange=_material(Color("#d78a39"),.38,.25)
	_mat.glass=_material(Color("#3d565f",.68),.17,.0)
	_mat.glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.glass.cull_mode=BaseMaterial3D.CULL_DISABLED
	_mat.glass.metallic_specular=.30
	_mat.interior=_material(Color("#30383b"),.82)
	_mat.seat=_material(Color("#68665e"),.84)
	_mat.lamp=_material(Color("#d9eeff"),.27,.05)
	_mat.lamp.emission_enabled=true;_mat.lamp.emission=Color("#d8eeff");_mat.lamp.emission_energy_multiplier=.75
	brake_mat=_material(Color("#a82519"),.28,.05)
	brake_mat.emission_enabled=true;brake_mat.emission=Color("#ff3126");brake_mat.emission_energy_multiplier=.28
	chassis=Node3D.new();chassis.name="SprungBody";add_child(chassis)
	_build_body()
	_build_cabin()
	_build_trim()
	_build_cargo()
	_wheel_mesh=_make_tire()
	_tread_mesh=_make_treads()
	for side in [-1.,1.]:
		_add_wheel(side,-1.29,true)
		_add_wheel(side,1.29,false)
	# Preserve independent pivots for animation, but batch each static model
	# part by real material so mobile WebGL avoids 150+ separate draw calls.
	_batch(chassis)
	_batch(cargo)
	for wheel in wheels:_batch(wheel)

func _batch(group:Node3D)->void:
	var buckets:Dictionary={}
	var children=group.get_children()
	for child in children:
		if not child is MeshInstance3D:continue
		var mi:=child as MeshInstance3D
		for surface in mi.mesh.get_surface_count():
			var material:Material=mi.material_override
			if not material:material=mi.mesh.surface_get_material(surface)
			var key:=material.get_instance_id() if material else 0
			if not buckets.has(key):
				buckets[key]={"verts":PackedVector3Array(),"norms":PackedVector3Array(),"index":PackedInt32Array(),"material":material}
			var bucket:Dictionary=buckets[key]
			var v:PackedVector3Array=bucket.verts;var normals:PackedVector3Array=bucket.norms;var ix:PackedInt32Array=bucket.index
			var ar:=mi.mesh.surface_get_arrays(surface)
			var source_v:PackedVector3Array=ar[Mesh.ARRAY_VERTEX]
			var source_n:PackedVector3Array=ar[Mesh.ARRAY_NORMAL]
			var start:=v.size()
			for i in source_v.size():
				v.append(mi.transform*source_v[i])
				normals.append((mi.basis*source_n[i]).normalized())
			if ar[Mesh.ARRAY_INDEX]!=null:
				var source_i:PackedInt32Array=ar[Mesh.ARRAY_INDEX]
				for i in source_i:ix.append(i+start)
			else:
				for i in source_v.size():ix.append(i+start)
			bucket.verts=v;bucket.norms=normals;bucket.index=ix
		group.remove_child(mi);mi.queue_free()
	var combined:=ArrayMesh.new()
	for key in buckets:
		var data:Dictionary=buckets[key]
		var ar:=[];ar.resize(Mesh.ARRAY_MAX)
		ar[Mesh.ARRAY_VERTEX]=data.verts;ar[Mesh.ARRAY_NORMAL]=data.norms;ar[Mesh.ARRAY_INDEX]=data.index
		combined.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,ar)
		combined.surface_set_material(combined.get_surface_count()-1,data.material)
	var batched:=MeshInstance3D.new();batched.name="BatchedPhysicalGeometry";batched.mesh=combined;group.add_child(batched)

func _mesh(parent:Node3D,mesh:Mesh,mat:Material,p:Vector3=Vector3.ZERO)->MeshInstance3D:
	var mi:=MeshInstance3D.new();mi.mesh=mesh;mi.material_override=mat;mi.position=p;parent.add_child(mi);return mi

func _box(parent:Node3D,p:Vector3,size:Vector3,mat:Material,rot:Vector3=Vector3.ZERO)->MeshInstance3D:
	var b:=BoxMesh.new();b.size=size
	var mi:=_mesh(parent,b,mat,p);mi.rotation_degrees=rot;return mi

func _bar(parent:Node3D,a:Vector3,b:Vector3,width:float,depth:float,mat:Material)->void:
	var v:=b-a;var m:=_box(parent,(a+b)*.5,Vector3(width,v.length(),depth),mat)
	var y:=v.normalized()
	var x:=Vector3.RIGHT-y*y.x
	if x.length_squared()<.01:x=Vector3.FORWARD-y*y.z
	x=x.normalized()
	m.basis=Basis(x,y,x.cross(y).normalized())

func _cylinder(parent:Node3D,p:Vector3,r:float,length:float,mat:Material,axis_x:bool=true)->MeshInstance3D:
	var mesh:=CylinderMesh.new();mesh.top_radius=r;mesh.bottom_radius=r;mesh.height=length
	mesh.radial_segments=24;mesh.rings=1
	var mi:=_mesh(parent,mesh,mat,p)
	mi.rotation.z=PI*.5 if axis_x else 0.
	return mi

func _tri(st:SurfaceTool,a:Vector3,b:Vector3,c:Vector3,out:Vector3)->void:
	if (c-a).cross(b-a).dot(out)<0.:
		var q:=b;b=c;c=q
	st.add_vertex(a);st.add_vertex(b);st.add_vertex(c)

func _quad(st:SurfaceTool,a:Vector3,b:Vector3,c:Vector3,d:Vector3,out:Vector3)->void:
	_tri(st,a,b,c,out);_tri(st,a,c,d,out)

func _finish(st:SurfaceTool,parent:Node3D,mat:Material)->MeshInstance3D:
	st.generate_normals();st.index()
	return _mesh(parent,st.commit(),mat)

func _shell_ring(z:float)->PackedVector3Array:
	var end:=absf(z)/2.13
	var w:=.944-.12*pow(end,8.)
	var top:=.988-.105*pow(end,7.)
	var arch:=.27
	for wz in [-1.29,1.29]:
		var d:float=absf(z-wz)
		if d<.462:arch=maxf(arch,RADIUS+sqrt(maxf(0.,.462*.462-d*d)))
	# True open wheel arches: raised outer side lower edge, central undertray
	# remains narrow and low. Rounded top shoulders taper at both ends.
	var lip:=minf(arch,top-.075)
	return PackedVector3Array([
		Vector3(-.52*w,.27,z),Vector3(-.82*w,lip-.025,z),
		Vector3(-w,lip,z),Vector3(-w,top-.12,z),Vector3(-.94*w,top-.035,z),
		Vector3(-.71*w,top,z),Vector3(0,top+.025,z),Vector3(.71*w,top,z),
		Vector3(.94*w,top-.035,z),Vector3(w,top-.12,z),Vector3(w,lip,z),
		Vector3(.82*w,lip-.025,z),Vector3(.52*w,.27,z)])

func _build_body()->void:
	var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ring_count:=46
	for i in ring_count-1:
		var a:=_shell_ring(lerpf(-2.13,2.13,float(i)/(ring_count-1)))
		var b:=_shell_ring(lerpf(-2.13,2.13,float(i+1)/(ring_count-1)))
		for j in a.size():
			var k:=(j+1)%a.size()
			var out:Vector3=(a[j]+a[k]+b[j]+b[k])*.25;out.z=0.;out.y-=.58
			_quad(st,a[j],a[k],b[k],b[j],out)
	for end in [-1.,1.]:
		var ring:=_shell_ring(2.13*end)
		for j in ring.size():
			_tri(st,Vector3(0,.60,2.13*end),ring[j],ring[(j+1)%ring.size()],Vector3(0,0,end))
	_finish(st,chassis,_mat.paint)
	# Real 3D semicircular moulded wheel-arch lips.
	var arches:=SurfaceTool.new();arches.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in [-1.,1.]:
		for wz in [-1.29,1.29]:
			for i in 20:
				var a:=PI*float(i)/20.;var b:=PI*float(i+1)/20.
				var x:float=side*.948
				var p0:=Vector3(x,RADIUS+.449*sin(a),wz+.449*cos(a))
				var p1:=Vector3(x,RADIUS+.449*sin(b),wz+.449*cos(b))
				var p2:=Vector3(x,RADIUS+.489*sin(b),wz+.489*cos(b))
				var p3:=Vector3(x,RADIUS+.489*sin(a),wz+.489*cos(a))
				_quad(arches,p0,p1,p2,p3,Vector3(side,0,0))
	_finish(arches,chassis,_mat.trim)

func _glass_quad(a:Vector3,b:Vector3,c:Vector3,d:Vector3,out:Vector3)->void:
	var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES);_quad(st,a,b,c,d,out);_finish(st,chassis,_mat.glass)

func _build_cabin()->void:
	# A-, B- and C-pillars, independent real transparent windscreens and
	# side glazing. The roof is narrow at top, broader at belt line.
	var bottom_y:=.985;var top_y:=1.535
	var fz:=-.78;var rz:=1.56;var ft:=-.28;var rt:=1.10
	var wb:=.835;var wt:=.700
	var roof:=SurfaceTool.new();roof.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a:=Vector3(-wt,top_y,ft);var b:=Vector3(wt,top_y,ft)
	var c:=Vector3(wt,top_y,rt);var d:=Vector3(-wt,top_y,rt)
	var aa:=a+Vector3(0,.055,.04);var bb:=b+Vector3(0,.055,.04)
	var cc:=c+Vector3(0,.055,-.04);var dd:=d+Vector3(0,.055,-.04)
	_quad(roof,aa,bb,cc,dd,Vector3.UP)
	for edge in [[a,b,bb,aa,Vector3.FORWARD],[b,c,cc,bb,Vector3.RIGHT],[c,d,dd,cc,Vector3.BACK],[d,a,aa,dd,Vector3.LEFT]]:
		_quad(roof,edge[0],edge[1],edge[2],edge[3],edge[4])
	_finish(roof,chassis,_mat.roof)
	_glass_quad(Vector3(-wb,bottom_y,fz),Vector3(wb,bottom_y,fz),b,a,Vector3(0,.4,-1))
	_glass_quad(Vector3(wb,bottom_y,rz),Vector3(-wb,bottom_y,rz),d,c,Vector3(0,.3,1))
	for side in [-1.,1.]:
		var low_f:=Vector3(side*wb,bottom_y,fz);var low_r:=Vector3(side*wb,bottom_y,rz)
		var high_f:=Vector3(side*wt,top_y,ft);var high_r:=Vector3(side*wt,top_y,rt)
		_glass_quad(low_f,low_r,high_r,high_f,Vector3(side,0,0))
		_bar(chassis,low_f,high_f,.073,.075,_mat.paint)
		_bar(chassis,low_r,high_r,.085,.08,_mat.paint)
		_bar(chassis,Vector3(side*.84,bottom_y,.22),Vector3(side*.70,top_y,.37),.062,.066,_mat.black)
		_bar(chassis,low_f,low_r,.049,.050,_mat.trim)
		_box(chassis,Vector3(side*.89,.97,-.34),Vector3(.10,.09,.15),_mat.black)
		_box(chassis,Vector3(side*1.003,1.04,-.37),Vector3(.18,.14,.25),_mat.paint)
		_box(chassis,Vector3(side*1.003,1.04,-.235),Vector3(.15,.10,.022),_mat.metal)
		# Seat cushions/backrests read through the real glazing.
		_box(chassis,Vector3(side*.37,.96,-.03),Vector3(.41,.18,.50),_mat.seat)
		_box(chassis,Vector3(side*.37,1.20,.18),Vector3(.40,.51,.13),_mat.seat,Vector3(9,0,0))
		_box(chassis,Vector3(side*.37,1.47,.23),Vector3(.20,.18,.13),_mat.black)
		_box(chassis,Vector3(side*.37,1.045,.69),Vector3(.42,.22,.43),_mat.seat)
		_box(chassis,Vector3(side*.37,1.24,.93),Vector3(.43,.40,.14),_mat.interior)
	_box(chassis,Vector3(0,1.04,-.64),Vector3(1.45,.20,.30),_mat.interior)
	_box(chassis,Vector3(0,.89,.33),Vector3(.18,.20,.75),_mat.interior)
	var steering:=TorusMesh.new();steering.inner_radius=.085;steering.outer_radius=.119;steering.rings=16;steering.ring_segments=10
	var wh:=_mesh(chassis,steering,_mat.black,Vector3(-.37,1.17,-.47));wh.rotation.x=deg_to_rad(68.)

func _build_trim()->void:
	# Grille, separate lamps, bumper/skid plates and rally hardware.
	_box(chassis,Vector3(0,.59,-2.139),Vector3(1.28,.24,.035),_mat.black)
	_box(chassis,Vector3(0,.36,-2.114),Vector3(1.50,.20,.11),_mat.trim)
	_box(chassis,Vector3(0,.28,-2.149),Vector3(.85,.09,.10),_mat.metal)
	for j in 3:
		_box(chassis,Vector3(0,.53+.074*j,-2.163),Vector3(1.12,.024,.022),_mat.metal)
	_box(chassis,Vector3(0,.70,-2.157),Vector3(.23,.105,.025),_mat.orange)
	for side in [-1.,1.]:
		_box(chassis,Vector3(side*.635,.81,-2.112),Vector3(.40,.17,.07),_mat.black)
		_box(chassis,Vector3(side*.635,.817,-2.154),Vector3(.34,.11,.02),_mat.lamp)
		_box(chassis,Vector3(side*.71,.48,-2.164),Vector3(.21,.10,.029),_mat.lamp)
		_box(chassis,Vector3(side*.72,.83,2.125),Vector3(.30,.14,.055),_mat.black)
		_box(chassis,Vector3(side*.72,.83,2.157),Vector3(.25,.095,.025),brake_mat)
		_box(chassis,Vector3(side*.90,.45,.03),Vector3(.069,.17,1.54),_mat.trim)
		_box(chassis,Vector3(side*.954,.69,.02),Vector3(.014,.069,1.04),_mat.orange)
		_box(chassis,Vector3(side*.945,.885,-.12),Vector3(.034,.039,.18),_mat.metal)
		_box(chassis,Vector3(side*.945,.885,.72),Vector3(.034,.039,.18),_mat.metal)
		_box(chassis,Vector3(side*.60,1.617,.47),Vector3(.055,.07,1.31),_mat.trim)
		_box(chassis,Vector3(side*.60,1.59,-.05),Vector3(.10,.08,.09),_mat.trim)
		_box(chassis,Vector3(side*.60,1.59,.98),Vector3(.10,.08,.09),_mat.trim)
		# Small black wheel mud-flaps with orange reflective detail.
		for wz in [-1.29,1.29]:
			_box(chassis,Vector3(side*.85,.24,wz+.43),Vector3(.24,.27,.035),_mat.rubber)
			_box(chassis,Vector3(side*.85,.17,wz+.454),Vector3(.15,.03,.009),_mat.orange)
	_box(chassis,Vector3(0,.43,2.117),Vector3(1.58,.21,.13),_mat.trim)
	_box(chassis,Vector3(0,.31,2.17),Vector3(.83,.09,.09),_mat.metal)
	_box(chassis,Vector3(0,.64,2.145),Vector3(.34,.11,.025),_mat.black)
	_box(chassis,Vector3(0,.64,2.163),Vector3(.29,.073,.015),_mat.roof)
	# Short rear roof spoiler and two split front hood stripes.
	_box(chassis,Vector3(0,1.57,1.19),Vector3(1.44,.067,.27),_mat.black)
	for side in [-1.,1.]:
		_box(chassis,Vector3(side*.17,1.018,-1.22),Vector3(.14,.012,.72),_mat.roof)

func _build_cargo()->void:
	# One low, strapped wood transit crate physically inside the rear cargo
	# bay (between seat backs and sloping rear glass). No fake HUD cargo:
	# it is visible through the existing transparent window.
	cargo=Node3D.new();cargo.name="SecuredDeliveryCargo";chassis.add_child(cargo)
	var plywood:=_material(Color("#bb955d"),.82)
	var timber:=_material(Color("#8b6738"),.84)
	var strap:=_material(Color("#303437"),.69)
	var label:=_material(Color("#e9e3c6"),.76)
	_box(cargo,Vector3(0,1.113,1.205),Vector3(.66,.216,.25),plywood)
	# Real thin slats, darker corner rails and seams on the back.
	for y in [1.025,1.100,1.175]:
		_box(cargo,Vector3(0,y,1.333),Vector3(.641,.064,.012),plywood)
	for x in [-.308,.308]:
		_box(cargo,Vector3(x,1.113,1.339),Vector3(.039,.223,.018),timber)
		_box(cargo,Vector3(x,1.225,1.205),Vector3(.039,.018,.26),timber)
	# Two securing straps actually wrap over the box and reach cargo deck.
	for x in [-.17,.17]:
		_box(cargo,Vector3(x,1.231,1.205),Vector3(.033,.014,.267),strap)
		_box(cargo,Vector3(x,1.119,1.343),Vector3(.033,.229,.012),strap)
		_bar(cargo,Vector3(x,1.016,1.347),Vector3(x,1.006,1.392),.027,.012,strap)
		_box(cargo,Vector3(x,1.232,1.265),Vector3(.044,.020,.036),_mat.metal)
	_box(cargo,Vector3(0,1.151,1.348),Vector3(.10,.061,.006),label)
	for x in [-.026,-.012,.002,.018]:
		_box(cargo,Vector3(x,1.151,1.352),Vector3(.006,.036,.002),strap)
	cargo.visible=_cargo_visible_requested

func set_cargo_visible(enabled:bool)->void:
	_cargo_visible_requested=enabled
	if is_instance_valid(cargo):cargo.visible=enabled

func set_ground_pose(pitch:float,roll:float,offset_y:float,dt:float)->void:
	# Render-only suspension alignment to ground-ray plane. The
	# CharacterBody collision, yaw and translation are never modified.
	var alpha:=1.-exp(-16.*dt)
	rotation.x=lerpf(rotation.x,clampf(pitch,-.13,.13),alpha)
	rotation.z=lerpf(rotation.z,clampf(roll,-.13,.13),alpha)
	position.y=lerpf(position.y,clampf(offset_y,-.22,.12),alpha)

func _make_tire()->Mesh:
	var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var profile:=[Vector2(-.148,.241),Vector2(-.148,.319),Vector2(-.114,.364),Vector2(-.078,.383),Vector2(.078,.383),Vector2(.114,.364),Vector2(.148,.319),Vector2(.148,.241),Vector2(-.148,.241)]
	for j in profile.size()-1:
		for i in 36:
			var a:=TAU*float(i)/36.;var b:=TAU*float(i+1)/36.
			var p:Vector2=profile[j];var q:Vector2=profile[j+1]
			var v0:=Vector3(p.x,p.y*cos(a),p.y*sin(a));var v1:=Vector3(p.x,p.y*cos(b),p.y*sin(b))
			var v2:=Vector3(q.x,q.y*cos(b),q.y*sin(b));var v3:=Vector3(q.x,q.y*cos(a),q.y*sin(a))
			var n:=Vector3(0,cos((a+b)*.5),sin((a+b)*.5))
			if j==0:n=Vector3.LEFT
			elif j==6:n=Vector3.RIGHT
			elif j==7:n=-n
			_quad(st,v0,v1,v2,v3,n)
	st.generate_normals();st.index();return st.commit()

func _make_treads()->Mesh:
	var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 28:
		var a:=TAU*float(i)/28.
		for lane in [-1.,0.,1.]:
			var t:float=a+.034*lane
			var axis:=Vector3(0,cos(t),sin(t));var tangent:=Vector3(0,-sin(t),cos(t))
			var center:=axis*.382+Vector3(lane*.075,0,0)
			var x:=Vector3(.032,0,0);var zz:=tangent*.027
			var pp:=[center-x-zz,center+x-zz,center+x+zz,center-x+zz]
			var top:=[pp[0]+axis*.008,pp[1]+axis*.008,pp[2]+axis*.008,pp[3]+axis*.008]
			_quad(st,top[0],top[1],top[2],top[3],axis)
			for j in 4:
				_quad(st,pp[j],pp[(j+1)%4],top[(j+1)%4],top[j],((pp[j]+pp[(j+1)%4])*.5-center).normalized())
	st.generate_normals();st.index();return st.commit()

func _add_wheel(side:float,z:float,front:bool)->void:
	var pivot:=Node3D.new();pivot.position=Vector3(side*.845,RADIUS,z);add_child(pivot)
	if front:steering_pivots.append(pivot)
	var spin:=Node3D.new();pivot.add_child(spin);wheels.append(spin)
	_mesh(spin,_wheel_mesh,_mat.rubber)
	_mesh(spin,_tread_mesh,_mat.tread)
	_cylinder(spin,Vector3(side*.095,0,0),.236,.11,_mat.trim)
	_cylinder(spin,Vector3(side*.151,0,0),.235,.020,_mat.metal)
	_cylinder(spin,Vector3(side*.168,0,0),.200,.022,_mat.black)
	_cylinder(spin,Vector3(side*.180,0,0),.062,.034,_mat.metal)
	for i in 7:
		var a:=TAU*i/7.
		var spoke:=_box(spin,Vector3(side*.181,.134*cos(a),.134*sin(a)),Vector3(.026,.16,.039),_mat.metal)
		spoke.rotation.x=a
	for i in 5:
		var a:=TAU*i/5.
		_cylinder(spin,Vector3(side*.203,.038*cos(a),.038*sin(a)),.008,.016,_mat.trim)

func drive(dt:float,signed_speed:float,steer_angle:float,slip:float,acceleration:float,braking:bool)->void:
	_wheel_angle=fposmod(_wheel_angle-signed_speed/RADIUS*dt,TAU)
	for wheel in wheels:wheel.rotation.x=_wheel_angle
	for front in steering_pivots:front.rotation.y=-steer_angle
	var target_roll:=clampf(-steer_angle*absf(signed_speed)*.008-slip*.007,-.057,.057)
	var target_pitch:=clampf(-acceleration*.003,-.035,.035)
	_roll=lerpf(_roll,target_roll,1.-exp(-6.*dt));_pitch=lerpf(_pitch,target_pitch,1.-exp(-6.*dt))
	chassis.rotation.z=_roll;chassis.rotation.x=_pitch
	brake_mat.emission_energy_multiplier=1.65 if braking else .28

func reset_state()->void:
	_wheel_angle=0.;_pitch=0.;_roll=0.
	for wheel in wheels:wheel.rotation.x=0.
	for front in steering_pivots:front.rotation.y=0.
	chassis.rotation=Vector3.ZERO
	rotation=Vector3.ZERO;position.y=0.
	brake_mat.emission_energy_multiplier=.28
