extends Node3D
## One fixed measured route. This module owns actual road geometry, contact
## surface classification, sequential oriented gates and the finish bay.
## No timer, controls, score, mode state or storage.
const ROAD_LENGTH:=1000.0
const APPROACH:=16.0
const RUNOUT:=35.0
const ROAD_HALF:=6.7
const WALL_OFFSET:=7.65
const WALL_THICK:=.48
const GATE_LATERAL:=7.1
const FINISH_BAY_FROM:=1003.0
const FINISH_BAY_TO:=1032.0
const BAY_HALF:=6.2
const MAX_VALID_SWEEP:=24.0
const GROUND_LAYER:=1
const ASPHALT:=0
const GRAVEL:=1
const SNOW:=2
const MUD:=3
const ZONE_STARTS:=[0.,240.,500.,750.]
const GATES:=[120.,240.,370.,500.,625.,750.,875.]
const COLS:=[-8.4,-7.4,-6.7,-3.4,0.,3.4,6.7,7.4,8.4]
const SIDECOLS:=[8.4,12.0,18.0,27.0,39.0]
const TYPE_NAMES:=["asphalt","gravel","snow","mud"]
const MATERIAL_PERIODS:=[.96,1.25,1.75,1.45]
const RELIEF_DEPTH:=[.49,.72,.47,.68]
const SPEC_LEVEL:=[.15,.16,.14,.40]
const MACRO_AMOUNT:=[.065,.10,.08,.13]
const COLOR_GAIN:=[.94,.94,.72,.81]
const COLOR_TINT:=[Vector3(1.,1.,1.),Vector3(.91,.96,1.07),Vector3(1.,1.,1.),Vector3(.93,.98,1.07)]
const TILE_AVERAGE:=[Vector3(.23,.25,.26),Vector3(.46,.43,.39),Vector3(.72,.78,.82),Vector3(.285,.210,.160)]
const PAD_SHADER:=preload("res://shaders/pad_surface.gdshader")

var ground:StaticBody3D
var road_surfaces:Array[MeshInstance3D]=[]
var roadside_surfaces:Array[MeshInstance3D]=[]
var path_points:=PackedVector3Array()
var path_distances:=PackedFloat32Array()
var path_rights:=PackedVector3Array()
var road_vertices:=PackedVector3Array()
var _passed:=0
var _built:=false
var _paint_vertices:=PackedVector3Array()
var _paint_normals:=PackedVector3Array()
var _paint_colors:=PackedColorArray()
var _surface_materials:Array[Material]=[]
var _shoulder_materials:Array[Material]=[]

func _ready()->void:build()

func _curve(u:float)->Vector3:
	# Broad, alternating turns rather than a generated open world or
	# hairpin circuit. Long gradual grade changes remain below 5%.
	return Vector3(40.*(1.-cos(u*TAU/500.))+11.*(1.-cos(u*TAU/240.)),
		2.3*(1.-cos(u*TAU/500.))+.7*(1.-cos(u*TAU/280.)),-u)

func _append(p:Vector3,s:float)->void:
	path_points.append(p);path_distances.append(s)

func _build_path()->void:
	if not path_points.is_empty():return
	# The approach is genuine driveable surface. Start is s=0, not spawn.
	for i in range(-int(APPROACH),0):_append(Vector3(0.,0.,-float(i)),float(i))
	var prev:=_curve(0.)
	_append(prev,0.)
	var travelled:=0.
	var boundary_index:=1
	var cut_distances:=[240.,500.,750.,ROAD_LENGTH]
	var u:=0.
	while travelled<ROAD_LENGTH:
		u+=1.
		var next:=_curve(u)
		var ds:=prev.distance_to(next)
		while boundary_index-1<cut_distances.size() and cut_distances[boundary_index-1]<=travelled+ds:
			var cut:float=cut_distances[boundary_index-1]
			var frac:=clampf((cut-travelled)/ds,0.,1.)
			_append(prev.lerp(next,frac),cut)
			boundary_index+=1
		if travelled+ds>=ROAD_LENGTH:break
		travelled+=ds
		if absf(path_distances[-1]-travelled)>.00001:_append(next,travelled)
		prev=next
	# Continue along final tangent, easing vertical grade to level in the
	# first 10m after the finish, then genuine braking/stop room to 1035m.
	var f:Vector3=(path_points[-1]-path_points[-2]).normalized()
	var horizontal:=Vector3(f.x,0.,f.z).normalized()
	var pitch:=asin(clampf(f.y,-1.,1.))
	var end:Vector3=path_points[-1]
	for i in range(1,int(RUNOUT)+1):
		var a:=pitch*(1.-smoothstep(0.,10.,float(i)-.5))
		end+=horizontal*cos(a)+Vector3.UP*sin(a)
		_append(end,ROAD_LENGTH+float(i))
	for i in path_points.size():
		var a:=path_points[maxi(i-1,0)]
		var b:=path_points[mini(i+1,path_points.size()-1)]
		var delta:=Vector3(b.x-a.x,0.,b.z-a.z).normalized()
		path_rights.append(Vector3(-delta.z,0.,delta.x))

func length_m()->float:return ROAD_LENGTH

func _row_at(s:float)->int:
	var lo:=0;var hi:=path_distances.size()-1
	while hi-lo>1:
		var mid:=(lo+hi)/2
		if path_distances[mid]<=s:lo=mid
		else:hi=mid
	return lo

func _center_local(s:float)->Vector3:
	_build_path()
	s=clampf(s,-APPROACH,ROAD_LENGTH+RUNOUT)
	var i:=_row_at(s)
	var t:=clampf((s-path_distances[i])/(path_distances[i+1]-path_distances[i]),0.,1.)
	return path_points[i].lerp(path_points[i+1],t)

func _right_at(s:float)->Vector3:
	s=clampf(s,-APPROACH,ROAD_LENGTH+RUNOUT)
	var i:=_row_at(s)
	var t:=clampf((s-path_distances[i])/(path_distances[i+1]-path_distances[i]),0.,1.)
	return path_rights[i].lerp(path_rights[i+1],t).normalized()

func _forward_at(s:float)->Vector3:
	var right:=_right_at(s)
	return Vector3(right.z,0.,-right.x)

func center_at(distance:float)->Vector3:
	return to_global(_center_local(distance))

func spawn_transform()->Transform3D:
	_build_path()
	var s:=-5.
	var r:=_right_at(s);var f:=_forward_at(s)
	return global_transform*Transform3D(Basis(r,Vector3.UP,-f),_center_local(s))

func _near_z(z:float)->int:
	# Z strictly decreases on the whole route. Binary search gives a
	# tiny candidate neighborhood for every wheel query, avoiding O(N)
	# work each physics frame. Remote queries have an exact fallback.
	var lo:=0;var hi:=path_points.size()-1
	while hi-lo>1:
		var mid:=(lo+hi)/2
		if path_points[mid].z>=z:lo=mid
		else:hi=mid
	return lo

func _projection_range(p:Vector3,first:int,last:int)->Vector4:
	var best:=INF;var best_s:=0.;var best_side:=0.;var index:=0.
	for i in range(maxi(0,first),mini(path_points.size()-1,last)):
		var a:=path_points[i];var b:=path_points[i+1]
		var dx:=b.x-a.x;var dz:=b.z-a.z
		var t:=clampf(((p.x-a.x)*dx+(p.z-a.z)*dz)/(dx*dx+dz*dz),0.,1.)
		var rx:=p.x-(a.x+t*dx);var rz:=p.z-(a.z+t*dz)
		var d2:=rx*rx+rz*rz
		if d2<best:
			best=d2;best_s=lerpf(path_distances[i],path_distances[i+1],t)
			var r:Vector3=path_rights[i].lerp(path_rights[i+1],t).normalized()
			best_side=rx*r.x+rz*r.z;index=float(i)+t
	return Vector4(best_s,best_side,best,index)

func _project(p:Vector3)->Vector4:
	_build_path()
	var i:=_near_z(p.z)
	var result:=_projection_range(p,i-28,i+29)
	# All omitted segments are farther than the search's Z interval when
	# the nearest result is within 22m. Otherwise scan exact entire route.
	if result.z>22.*22.:result=_projection_range(p,0,path_points.size()-1)
	return result

func distance_at(world_pos:Vector3)->float:
	return _project(to_local(world_pos)).x

func _zone(s:float)->int:
	if s<240.:return ASPHALT
	if s<500.:return GRAVEL
	if s<750.:return SNOW
	return MUD

func surface_at(world_pos:Vector3)->int:
	var p:=to_local(world_pos)
	var s:=_project(p).x
	# When a wheel straddles a curved boundary, use the actual oriented
	# shared cross-section plane rather than a close-but-different nearest
	# centerline chord. Both visual meshes and classifier agree.
	for i in range(1,ZONE_STARTS.size()):
		var boundary:float=ZONE_STARTS[i]
		if absf(s-boundary)<12.:
			return i if (p-_center_local(boundary)).dot(_forward_at(boundary))>=0. else i-1
	return _zone(s)

func reset_progress()->void:
	_passed=0

func _crosses(a:Vector3,b:Vector3,s:float)->bool:
	var center:=_center_local(s);var f:=_forward_at(s);var r:=_right_at(s)
	var d0:float=(a-center).dot(f);var d1:float=(b-center).dot(f)
	if d0>=0. or d1<0. or d1<=d0:return false
	var q:=a.lerp(b,-d0/(d1-d0))-center
	return absf(q.dot(r))<=GATE_LATERAL and absf(q.y)<=1.6

func advance(prev:Vector3,curr:Vector3)->Dictionary:
	var a:=to_local(prev);var b:=to_local(curr)
	var projected:=_project(b)
	var s:=projected.x
	var valid_sweep:=prev.distance_to(curr)<=MAX_VALID_SWEEP
	var crossed_finish:=false
	if valid_sweep:
		# Only the next mandatory gate can increment; teleporting to a later
		# one, reverse crossing, or outside-lane passes confer no progress.
		while _passed<GATES.size() and _crosses(a,b,GATES[_passed]):_passed+=1
		crossed_finish=_crosses(a,b,ROAD_LENGTH)
	var center:=_center_local(s)
	var in_bay:=s>=FINISH_BAY_FROM and s<=FINISH_BAY_TO and absf(projected.y)<=BAY_HALF and absf(b.y-center.y)<=1.6
	return {"passed":_passed,"total":GATES.size(),"progress_m":clampf(s,0.,ROAD_LENGTH),"finish_crossed":crossed_finish,"all_checkpoints":_passed==GATES.size(),"inside_finish":in_bay}

func _plain(color:Color,roughness:float=.9)->StandardMaterial3D:
	var m:=StandardMaterial3D.new()
	m.albedo_color=color;m.roughness=roughness;m.metallic_specular=.11
	return m

func _texture(path:String)->Texture2D:
	if ResourceLoader.exists(path):return load(path) as Texture2D
	var image:=Image.load_from_file(path)
	if image==null or image.is_empty():push_error("Missing route material: "+path);return null
	image.generate_mipmaps();return ImageTexture.create_from_image(image)

func _surface_material(id:int,darkening:float=1.)->ShaderMaterial:
	var m:=ShaderMaterial.new();m.resource_name="Route_"+TYPE_NAMES[id];m.shader=PAD_SHADER
	var prefix:="res://assets/surfaces/"+str(TYPE_NAMES[id])
	m.set_shader_parameter("albedo_tex",_texture(prefix+"_diff.png"))
	m.set_shader_parameter("detail_tex",_texture(prefix+"_detail.png"))
	m.set_shader_parameter("period",MATERIAL_PERIODS[id])
	m.set_shader_parameter("relief_strength",RELIEF_DEPTH[id])
	m.set_shader_parameter("specular_level",SPEC_LEVEL[id])
	m.set_shader_parameter("macro_amount",MACRO_AMOUNT[id])
	m.set_shader_parameter("color_gain",float(COLOR_GAIN[id])*darkening)
	m.set_shader_parameter("average_srgb",TILE_AVERAGE[id])
	m.set_shader_parameter("color_tint",COLOR_TINT[id])
	return m

func _road_offset(q:float)->float:
	var r:=absf(q)
	return -.033*minf(1.,r/ROAD_HALF)-.112*smoothstep(ROAD_HALF,8.4,r)

func _road_point(s:float,q:float)->Vector3:
	var p:=_center_local(s)+_right_at(s)*q
	p.y+=_road_offset(q)
	return p

func _surface_arrays(v:PackedVector3Array,n:PackedVector3Array,uv:PackedVector2Array,tan:PackedFloat32Array,idx:PackedInt32Array)->Array:
	var data:=[];data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX]=v;data[Mesh.ARRAY_NORMAL]=n;data[Mesh.ARRAY_TEX_UV]=uv;data[Mesh.ARRAY_TANGENT]=tan;data[Mesh.ARRAY_INDEX]=idx
	return data

func _add_mesh(label:String,mesh:ArrayMesh,solid:bool,shadow:bool=false)->MeshInstance3D:
	var obj:=MeshInstance3D.new();obj.name=label;obj.mesh=mesh
	obj.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(obj)
	if solid:
		var body:=StaticBody3D.new();body.name=label+"Collision";body.collision_layer=GROUND_LAYER;body.collision_mask=0
		var c:=CollisionShape3D.new();c.shape=mesh.create_trimesh_shape();body.add_child(c);add_child(body)
		if ground==null:ground=body
	return obj

func _build_road()->void:
	var nc:=COLS.size()
	for i in path_points.size():
		for q in COLS:road_vertices.append(path_points[i]+path_rights[i]*float(q)+Vector3.UP*_road_offset(q))
	for id in TYPE_NAMES.size():
		var first:=0 if id==0 else _row_at(ZONE_STARTS[id])
		var last:=path_points.size()-1 if id==3 else _row_at(ZONE_STARTS[id+1])
		var v:=PackedVector3Array();var n:=PackedVector3Array();var uv:=PackedVector2Array();var tan:=PackedFloat32Array();var inner:=PackedInt32Array();var edge:=PackedInt32Array()
		for i in range(first,last+1):
			var f:Vector3=(path_points[mini(i+1,path_points.size()-1)]-path_points[maxi(i-1,0)]).normalized()
			var r:Vector3=path_rights[i]
			for j in nc:
				var a:float=COLS[maxi(0,j-1)];var b:float=COLS[mini(nc-1,j+1)]
				var cross:=r*(b-a)+Vector3.UP*(_road_offset(b)-_road_offset(a))
				var normal:=cross.cross(f).normalized()
				v.append(road_vertices[i*nc+j]);n.append(normal)
				uv.append(Vector2(COLS[j],path_distances[i]))
				var t:=cross.normalized();tan.append_array(PackedFloat32Array([t.x,t.y,t.z,1.]))
				if i>first and j>0:
					var d:=(i-first)*nc+j;var b0:=d-nc;var a0:=b0-1;var c:=d-1
					var ids:=PackedInt32Array([a0,c,b0,b0,c,d])
					if absf(.5*(COLS[j-1]+COLS[j]))<ROAD_HALF:inner.append_array(ids)
					else:edge.append_array(ids)
		var mesh:=ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,_surface_arrays(v,n,uv,tan,inner))
		mesh.surface_set_material(0,_surface_materials[id])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,_surface_arrays(v,n,uv,tan,edge))
		mesh.surface_set_material(1,_shoulder_materials[id])
		road_surfaces.append(_add_mesh("Route_"+TYPE_NAMES[id],mesh,true))

func _tri_height(x:float,z:float,a:Vector3,b:Vector3,c:Vector3)->float:
	var ux:=b.x-a.x;var uz:=b.z-a.z;var vx:=c.x-a.x;var vz:=c.z-a.z
	var denom:=ux*vz-uz*vx
	if absf(denom)<.000001:return -INF
	var dx:=x-a.x;var dz:=z-a.z
	var u:float=(dx*vz-dz*vx)/denom;var w:float=(ux*dz-uz*dx)/denom
	if u<-.00001 or w<-.00001 or u+w>1.00001:return -INF
	return a.y+u*(b.y-a.y)+w*(c.y-a.y)

func _actual_road_height(p:Vector3,projection:Vector4)->float:
	var row:=floori(projection.w)
	var nc:=COLS.size();var best:=-INF
	for i in range(maxi(0,row-3),mini(path_points.size()-1,row+4)):
		for j in nc-1:
			var a:=i*nc+j;var b:=a+1;var c:=a+nc;var d:=c+1
			best=maxf(best,_tri_height(p.x,p.z,road_vertices[a],road_vertices[c],road_vertices[b]))
			best=maxf(best,_tri_height(p.x,p.z,road_vertices[b],road_vertices[c],road_vertices[d]))
	return best

func height_at(world_pos:Vector3)->float:
	# Exact visible/physical road height by actual triangulation. Cosmetic
	# particles beyond the closed shoulders use the roadside profile.
	var p:=to_local(world_pos)
	var projection:=_project(p)
	var h:=-INF
	if absf(projection.y)<=8.6:h=_actual_road_height(p,projection)
	if not is_finite(h):h=_side_height(projection.x,projection.y)
	return to_global(Vector3(p.x,h,p.z)).y

func _side_height(s:float,q:float)->float:
	var center:=_center_local(s)
	var dist:=absf(q)
	if dist<=8.4:return center.y+_road_offset(q)
	var influence:=smoothstep(8.4,18.,dist)
	var side:=signf(q)
	# Coherent quiet winter roadside ridges, within 39m of the route.
	var ridge:=1.6+1.25*sin(s*.025+side*1.7)+.85*sin(s*.041+side*.9)
	var h:=center.y+_road_offset(8.4)+influence*ridge
	return lerpf(h,-3.1,smoothstep(24.,39.,dist))

func _build_roadside()->void:
	var outer_mat:=_surface_material(SNOW,.88)
	outer_mat.set_shader_parameter("period",3.4)
	outer_mat.set_shader_parameter("macro_amount",.17)
	for sign_ in [-1.,1.]:
		var v:=PackedVector3Array();var n:=PackedVector3Array();var uv:=PackedVector2Array();var tan:=PackedFloat32Array();var idx:=PackedInt32Array()
		var nc:=SIDECOLS.size()
		var stride_indices:=PackedInt32Array()
		for i in range(0,path_points.size(),4):stride_indices.append(i)
		if stride_indices[-1]!=path_points.size()-1:stride_indices.append(path_points.size()-1)
		for row in stride_indices.size():
			var i:int=stride_indices[row]
			var s:float=path_distances[i];var center:=path_points[i];var r:=path_rights[i]
			for j in nc:
				var q:float=SIDECOLS[j]*sign_
				var p:=center+r*q;p.y=_side_height(s,q)
				v.append(p);n.append(Vector3.UP);uv.append(Vector2(p.x,p.z));tan.append_array(PackedFloat32Array([1.,0.,0.,-1.]))
				if row>0 and j>0:
					var d:=row*nc+j;var b:=d-nc;var a:=b-1;var c:=d-1
					if sign_>0.:idx.append_array(PackedInt32Array([a,c,b,b,c,d]))
					else:idx.append_array(PackedInt32Array([a,b,c,b,d,c]))
		var sums:=PackedVector3Array();sums.resize(v.size())
		for i in range(0,idx.size(),3):
			var a:=idx[i];var b:=idx[i+1];var c:=idx[i+2]
			var normal:Vector3=(v[c]-v[a]).cross(v[b]-v[a])
			for k in [a,b,c]:sums[k]+=normal
		for i in v.size():n[i]=sums[i].normalized()
		var mesh:=ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,_surface_arrays(v,n,uv,tan,idx))
		mesh.surface_set_material(0,outer_mat)
		roadside_surfaces.append(_add_mesh("WinterVerge_%d"%int(sign_),mesh,false))
	var backdrop:=MeshInstance3D.new();backdrop.name="WinterHorizonGround"
	var plane:=PlaneMesh.new();plane.size=Vector2(1800.,2200.)
	backdrop.mesh=plane;backdrop.position=Vector3(0.,-3.12,-510.)
	backdrop.material_override=_plain(Color("#9aacab"),.98);backdrop.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(backdrop)

func _wall_face(v:PackedVector3Array,n:PackedVector3Array,a:Vector3,b:Vector3,c:Vector3,d:Vector3,out:Vector3)->void:
	var normal:Vector3=(c-a).cross(b-a).normalized()
	if normal.dot(out)<0.:
		for p in [a,c,b,b,c,d]:v.append(p);n.append(-normal)
	else:
		for p in [a,b,c,b,d,c]:v.append(p);n.append(normal)

func _wall_ring(i:int,side:float)->PackedVector3Array:
	var center:=path_points[i];var r:=path_rights[i]*side
	var inner:=center+r*(WALL_OFFSET-WALL_THICK*.5)
	var outer:=center+r*(WALL_OFFSET+WALL_THICK*.5)
	inner.y+=_road_offset(WALL_OFFSET)-.08;outer.y=inner.y
	return PackedVector3Array([inner,inner+Vector3.UP*.84,outer+Vector3.UP*.84,outer])

func _build_walls()->void:
	var wall_mat:=_plain(Color("#74878e"),.89)
	for side in [-1.,1.]:
		var v:=PackedVector3Array();var n:=PackedVector3Array()
		for i in path_points.size()-1:
			var a:=_wall_ring(i,side);var b:=_wall_ring(i+1,side)
			var outward:Vector3=path_rights[i]*side
			_wall_face(v,n,a[0],a[1],b[0],b[1],-outward)
			_wall_face(v,n,a[1],a[2],b[1],b[2],Vector3.UP)
			_wall_face(v,n,a[2],a[3],b[2],b[3],outward)
		var arrays:=[];arrays.resize(Mesh.ARRAY_MAX);arrays[Mesh.ARRAY_VERTEX]=v;arrays[Mesh.ARRAY_NORMAL]=n
		var mesh:=ArrayMesh.new();mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays);mesh.surface_set_material(0,wall_mat)
		_add_mesh("ContinuousBarrier_%d"%int(side),mesh,true)
	# Physical closed caps are outside the route and finish runout.
	for s in [-APPROACH+.24,ROAD_LENGTH+RUNOUT-.24]:
		var p:=_center_local(s);var r:=_right_at(s);var f:=_forward_at(s)
		var body:=StaticBody3D.new();body.name="BoundaryCap_%d"%int(s)
		body.collision_layer=GROUND_LAYER;body.collision_mask=0
		body.transform=Transform3D(Basis(r,Vector3.UP,-f),p+Vector3.UP*.34)
		var shape:=BoxShape3D.new();shape.size=Vector3(WALL_OFFSET*2.+WALL_THICK,.82,.48)
		var col:=CollisionShape3D.new();col.shape=shape;body.add_child(col)
		var box:=BoxMesh.new();box.size=shape.size
		var visual:=MeshInstance3D.new();visual.mesh=box;visual.material_override=wall_mat;body.add_child(visual)
		add_child(body)

func _paint_quad(s0:float,s1:float,q0:float,q1:float,color:Color)->void:
	var a:=_road_point(s0,q0)+Vector3.UP*.012;var b:=_road_point(s0,q1)+Vector3.UP*.012
	var c:=_road_point(s1,q0)+Vector3.UP*.012;var d:=_road_point(s1,q1)+Vector3.UP*.012
	for p in [a,c,b,b,c,d]:
		_paint_vertices.append(p);_paint_normals.append(Vector3.UP);_paint_colors.append(color)

func _build_markings()->void:
	var white:=Color("#e1e0d1");var gold:=Color("#d4a654")
	for s in range(4,237,9):_paint_quad(s,s+4.,-.075,.075,white)
	for s in range(-12,240,3):
		_paint_quad(s,minf(float(s+3),240.),-6.45,-6.32,white)
		_paint_quad(s,minf(float(s+3),240.),6.32,6.45,white)
	for s in GATES:
		for q in [-6.2,-4.2,4.2,6.2]:_paint_quad(s-.12,s+.12,q-.45,q+.45,gold)
	# Genuine start and finish transverse checker line rendered in mesh.
	for s in [0.,ROAD_LENGTH]:
		for i in 18:
			_paint_quad(s-.26,s+.26,-6.5+float(i)*13./18.,-6.5+float(i+1)*13./18.,white if i%2==0 else Color("#343a3b"))
	# Delivery stop box: lane-width side bars and stop marker, not collider.
	for s in range(int(FINISH_BAY_FROM),int(FINISH_BAY_TO),2):
		_paint_quad(s,minf(s+2.,FINISH_BAY_TO),-BAY_HALF,-BAY_HALF+.17,gold)
		_paint_quad(s,minf(s+2.,FINISH_BAY_TO),BAY_HALF-.17,BAY_HALF,gold)
	_paint_quad(FINISH_BAY_TO-.25,FINISH_BAY_TO+.10,-BAY_HALF,BAY_HALF,gold)
	var arrays:=[];arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=_paint_vertices;arrays[Mesh.ARRAY_NORMAL]=_paint_normals;arrays[Mesh.ARRAY_COLOR]=_paint_colors
	var mesh:=ArrayMesh.new();mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var m:=StandardMaterial3D.new();m.vertex_color_use_as_albedo=true;m.vertex_color_is_srgb=true;m.roughness=.94;mesh.surface_set_material(0,m)
	_add_mesh("RoutePaintAndDeliveryBay",mesh,false)

func _box_batch(label:String,size:Vector3,poses:Array[Transform3D],color:Color)->void:
	if poses.is_empty():return
	var box:=BoxMesh.new();box.size=size
	var mm:=MultiMesh.new();mm.transform_format=MultiMesh.TRANSFORM_3D;mm.mesh=box;mm.instance_count=poses.size()
	for i in poses.size():mm.set_instance_transform(i,poses[i])
	var obj:=MultiMeshInstance3D.new();obj.name=label;obj.multimesh=mm;obj.material_override=_plain(color);obj.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF;add_child(obj)

func _pose(s:float,q:float,y:float)->Transform3D:
	var forward:=_forward_at(s);var right:=_right_at(s)
	return Transform3D(Basis(right,Vector3.UP,-forward),_road_point(s,q)+Vector3.UP*y)

func _label(text:String,s:float,q:float,y:float,size:float,ground_label:bool=false)->void:
	var l:=Label3D.new();l.name="RouteSign";l.text=text;l.font_size=64;l.pixel_size=size;l.outline_size=6;l.modulate=Color("#f4eed9");l.outline_modulate=Color("#25323b")
	var tf:=_pose(s,q,y)
	if ground_label:tf.basis=Basis(_right_at(s),_forward_at(s),Vector3.UP)
	l.transform=tf;l.no_depth_test=false;add_child(l)

func _build_signs()->void:
	var posts:Array[Transform3D]=[];var beams:Array[Transform3D]=[];var flags:Array[Transform3D]=[];var warning:Array[Transform3D]=[];var warning_posts:Array[Transform3D]=[];var reflectors:Array[Transform3D]=[]
	for s in [0.,ROAD_LENGTH]:
		for side in [-1.,1.]:posts.append(_pose(s,side*8.15,2.20))
		beams.append(_pose(s,0.,4.40))
		_label("СТАРТ" if s==0. else "ФИНИШ",s-.34,0.,4.43,.0185)
	for i in GATES.size():
		var s:float=GATES[i]
		for side in [-1.,1.]:
			flags.append(_pose(s,side*8.03,1.15))
			_label("%02d"%(i+1),s-.19,side*8.03,1.75,.0115)
		var text: String=TYPE_NAMES[_zone(s)].to_upper()
		if s in [240.,500.,750.]:
			var names:=["АСФАЛЬТ","ГРАВИЙ","СНЕГ","ГРЯЗЬ"]
			warning_posts.append(_pose(s-2.,8.1,.70));warning.append(_pose(s-2.,8.1,1.65));_label(names[_zone(s)],s-2.3,8.1,1.65,.013)
	for s in [930.,970.]:
		warning_posts.append(_pose(s,8.1,.70));warning.append(_pose(s,8.1,1.65));_label("СБРОСЬ\nСКОРОСТЬ" if s==930. else "СТОП\nПОСЛЕ ФИНИША",s-.28,8.1,1.65,.010)
	_label("СТОП",1026.,0.,.04,.026,true)
	for s in range(-10,int(ROAD_LENGTH+RUNOUT),14):
		for side in [-1.,1.]:reflectors.append(_pose(s,side*(WALL_OFFSET-WALL_THICK*.5-.017),.54))
	_box_batch("StartFinishSupports",Vector3(.24,4.65,.24),posts,Color("#3b535b"))
	_box_batch("StartFinishBeams",Vector3(16.8,.73,.45),beams,Color("#314b55"))
	_box_batch("CheckpointFlagposts",Vector3(.18,2.3,.18),flags,Color("#dca14c"))
	_box_batch("SideSignBoards",Vector3(2.65,1.06,.15),warning,Color("#334f59"))
	_box_batch("SideSignSupports",Vector3(.18,1.4,.18),warning_posts,Color("#53666d"))
	_box_batch("BarrierReflectors",Vector3(.045,.14,.42),reflectors,Color("#e0a74f"))

func _tree_mesh()->ArrayMesh:
	# Original lightweight three-tier snowy evergreen silhouette, no
	# photographic cards or scanned high-poly assets.
	var v:=PackedVector3Array();var n:=PackedVector3Array();var colors:=PackedColorArray()
	for tier in 3:
		var radius:float=[1.55,1.18,.75][tier]
		var bottom:float=[.9,2.15,3.25][tier]
		var top:float=[3.35,4.20,5.15][tier]
		for i in 7:
			var a:=TAU*float(i)/7.;var b:=TAU*float(i+1)/7.
			var A:=Vector3(cos(a)*radius,bottom+.07*sin(a*3.),sin(a)*radius)
			var B:=Vector3(cos(b)*radius,bottom+.07*sin(b*3.),sin(b)*radius)
			var C:=Vector3(.04*sin(tier),top,.06*cos(tier))
			var normal:Vector3=(B-A).cross(C-A).normalized()
			if normal.dot((A+B)*.5-Vector3(0.,bottom,0.))<0.:normal=-normal
			var tint:=Color("#48655e").lerp(Color("#96b2aa"),float((i+tier)%3)*.23)
			for p in [A,C,B]:v.append(p);n.append(normal);colors.append(tint)
	var ar:=[];ar.resize(Mesh.ARRAY_MAX);ar[Mesh.ARRAY_VERTEX]=v;ar[Mesh.ARRAY_NORMAL]=n;ar[Mesh.ARRAY_COLOR]=colors
	var mesh:=ArrayMesh.new();mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,ar);var m:=_plain(Color.WHITE);m.vertex_color_use_as_albedo=true;m.vertex_color_is_srgb=true;m.cull_mode=BaseMaterial3D.CULL_DISABLED;mesh.surface_set_material(0,m)
	return mesh

func _build_trees()->void:
	var rng:=RandomNumberGenerator.new();rng.seed=289641
	var poses:Array[Transform3D]=[];var trunks:Array[Transform3D]=[]
	for side in [-1.,1.]:
		for i in range(12,int(ROAD_LENGTH)+10,10):
			if rng.randf()<.29:continue
			var s:float=float(i)+rng.randf_range(-2.5,2.5)
			var q:float=side*rng.randf_range(12.0,31.)
			var center:=_center_local(s)+_right_at(s)*q
			center.y=_side_height(s,q)-.18
			var scale:=rng.randf_range(.70,1.52)
			var basis:=Basis(Vector3.UP,rng.randf_range(0.,TAU)).scaled(Vector3(scale,scale,scale))
			poses.append(Transform3D(basis,center))
			trunks.append(Transform3D(basis,center+Vector3.UP*1.06*scale))
	var foliage:=MultiMesh.new();foliage.transform_format=MultiMesh.TRANSFORM_3D;foliage.mesh=_tree_mesh();foliage.instance_count=poses.size()
	for i in poses.size():foliage.set_instance_transform(i,poses[i])
	var m:=MultiMeshInstance3D.new();m.name="WinterConifers";m.multimesh=foliage;m.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF;add_child(m)
	_box_batch("TreeTrunks",Vector3(.23,2.12,.23),trunks,Color("#655f52"))

func build()->void:
	if _built:return
	_built=true
	_build_path()
	for id in TYPE_NAMES.size():
		_surface_materials.append(_surface_material(id))
		_shoulder_materials.append(_surface_material(id,.82))
	_build_road()
	_build_roadside()
	_build_walls()
	_build_markings()
	_build_signs()
	_build_trees()
	reset_progress()
	print("SNOWLINE_ROUTE length=",length_m()," rows=",path_points.size()," gates=",GATES.size()," spawn=",spawn_transform().origin," runout=",RUNOUT)
