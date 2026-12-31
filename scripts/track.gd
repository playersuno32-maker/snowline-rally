extends Node3D
## Flat four-surface control test pad only: all actual collision stays y=0.
## The four exact visual bands and contact classification share boundaries.
## No route, checkpoints, lap rules or progress.
const HALF_WIDTH := 110.0
const HALF_LENGTH := 160.0
const GROUND_LAYER := 1
const SPAWN := Vector3(0.,0.,138.)
const ASPHALT := 0
const GRAVEL := 1
const SNOW := 2
const MUD := 3
const TYPE_Z_MIN := [80.,0.,-80.,-160.]
const TYPE_Z_MAX := [160.,80.,0.,-80.]
const TYPE_NAMES := ["asphalt","gravel","snow","mud"]
const MATERIAL_PERIODS := [.96,1.25,1.75,1.45]
const RELIEF_DEPTH := [.49,.72,.47,.68]
const SPEC_LEVEL := [.15,.16,.14,.40]
const MACRO_AMOUNT := [.065,.10,.08,.13]
const COLOR_GAIN := [.94,.94,.72,.81]
const COLOR_TINT := [Vector3(1.,1.,1.),Vector3(.91,.96,1.07),Vector3(1.,1.,1.),Vector3(.93,.98,1.07)]
const TILE_AVERAGE := [Vector3(.23,.25,.26),Vector3(.46,.43,.39),Vector3(.72,.78,.82),Vector3(.285,.210,.160)]
const PAD_SHADER := preload("res://shaders/pad_surface.gdshader")
var ground: StaticBody3D
var _mark_vertices := PackedVector3Array()
var _mark_colors := PackedColorArray()
var _mark_normals := PackedVector3Array()
var _built := false

func _ready() -> void:
	build()

func spawn_transform() -> Transform3D:
	return Transform3D(Basis.IDENTITY, SPAWN)

func surface_at(world_position: Vector3) -> int:
	# Query the actual rendered pad local space. Main owns track transform;
	# visual band quads are generated in exactly these same coordinates.
	var z := to_local(world_position).z
	if z >= 80.0: return ASPHALT
	if z >= 0.0: return GRAVEL
	if z >= -80.0: return SNOW
	return MUD

func build() -> void:
	if _built:
		return
	_built = true
	# The single broad plane has exact y=0 top of a solid static box.
	ground = _solid_box("FlatGround", Vector3(HALF_WIDTH*2.0, .45, HALF_LENGTH*2.0), Vector3(0.0,-.225,0.0), _plain(Color("#566364")), true)
	# Retain the actual single flat sealed collision box. Render only 4
	# genuine co-planar band quads without an overlapping old asphalt skin.
	var old_skin := ground.get_node("Visible") as MeshInstance3D
	old_skin.visible = false
	_build_surfaces()
	# The adjoining visible safety area adds a natural horizon, but is not
	# a separate drivable surface or a track. Players stay within the walls.
	var surround := MeshInstance3D.new()
	surround.name = "BeyondTestPad"
	var surroundings := PlaneMesh.new()
	surroundings.size = Vector2(1200.,1200.)
	surround.mesh = surroundings
	surround.position.y = -.46
	surround.material_override = _plain(Color("#717b79"), 1.)
	surround.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(surround)
	_markings()
	_boundary()

func _plain(color: Color, roughness: float = .9) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	material.metallic_specular = .11
	return material

func _texture(path: String) -> Texture2D:
	# Standard imported textures on all export platforms. The optional
	# editor-free raw fallback also supports isolated native QA.
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	var image := Image.load_from_file(path)
	if image == null or image.is_empty():
		push_error("Missing original pad texture: "+path)
		return null
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func _surface_material(id: int) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.resource_name = "Pad_" + TYPE_NAMES[id]
	material.shader = PAD_SHADER
	var prefix := "res://assets/surfaces/" + str(TYPE_NAMES[id])
	material.set_shader_parameter("albedo_tex",_texture(prefix+"_diff.png"))
	material.set_shader_parameter("detail_tex",_texture(prefix+"_detail.png"))
	material.set_shader_parameter("period",MATERIAL_PERIODS[id])
	material.set_shader_parameter("relief_strength",RELIEF_DEPTH[id])
	material.set_shader_parameter("specular_level",SPEC_LEVEL[id])
	material.set_shader_parameter("macro_amount",MACRO_AMOUNT[id])
	material.set_shader_parameter("color_gain",COLOR_GAIN[id])
	material.set_shader_parameter("average_srgb",TILE_AVERAGE[id])
	material.set_shader_parameter("color_tint",COLOR_TINT[id])
	return material

func _build_surfaces() -> void:
	var mesh := ArrayMesh.new()
	for id in TYPE_NAMES.size():
		var z0: float = TYPE_Z_MIN[id]
		var z1: float = TYPE_Z_MAX[id]
		var vertices := PackedVector3Array([
			Vector3(-HALF_WIDTH,0.,z0),Vector3(HALF_WIDTH,0.,z0),
			Vector3(-HALF_WIDTH,0.,z1),Vector3(HALF_WIDTH,0.,z1)])
		var uv := PackedVector2Array()
		var normals := PackedVector3Array()
		var tangents := PackedFloat32Array()
		for p in vertices:
			uv.append(Vector2(p.x,p.z))
			normals.append(Vector3.UP)
			# UV v increases +Z; correct tangent-space normal handedness.
			tangents.append_array(PackedFloat32Array([1.,0.,0.,-1.]))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TANGENT] = tangents
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0,1,2,1,3,2])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		mesh.surface_set_material(id,_surface_material(id))
	var bands := MeshInstance3D.new()
	bands.name = "FourPhysicalSurfaceBands"
	bands.mesh = mesh
	bands.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(bands)

func _solid_box(label: String, dimensions: Vector3, location: Vector3, material: Material, collidable: bool) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.position = location
	body.collision_layer = GROUND_LAYER
	body.collision_mask = 0
	var visual := MeshInstance3D.new()
	visual.name = "Visible"
	var box := BoxMesh.new()
	box.size = dimensions
	visual.mesh = box
	visual.material_override = material
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(visual)
	if collidable:
		var collider := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = dimensions
		collider.shape = shape
		body.add_child(collider)
	add_child(body)
	return body

func _quad(x0: float, x1: float, z0: float, z1: float, color: Color) -> void:
	# Actual painted markings have no separate collision layer and lie
	# only one centimeter over the physical pavement.
	var a := Vector3(x0,.012,z0)
	var b := Vector3(x1,.012,z0)
	var c := Vector3(x0,.012,z1)
	var d := Vector3(x1,.012,z1)
	for p: Vector3 in [a,b,c,b,d,c]:
		_mark_vertices.append(p)
		_mark_normals.append(Vector3.UP)
		_mark_colors.append(color)

func _markings() -> void:
	var chalk := Color("#d1d5cf")
	var pale := Color("#b7c2c1")
	var amber := Color("#c69a43")
	# Asphalt retains a short painted lane reference only. Other surfaces
	# have unobtrusive side ticks instead of pavement lines across dirt.
	for z in range(85,156,10):
		_quad(-.09,.09,float(z)-2.0,float(z)+2.0,chalk)
	for x in [-7.0,7.0]:
		_quad(float(x)-.075,float(x)+.075,82.,156.,pale)
	for z in [100.,120.,140.]:
		_quad(-18.,-15.5,z-.07,z+.07,pale)
		_quad(15.5,18.,z-.07,z+.07,pale)
	# Small high-contrast transition ticks well off the central lane,
	# at the actual shared visual and physical classification boundaries.
	for z in [80.,0.,-80.]:
		for x in [-25.,-18.,18.,25.]:
			_quad(x-.10,x+.10,z-.65,z+.65,amber)
	# Sparse flat ground labels at side of each test band: no barriers or
	# gameplay checkpoints inside the wide flat test space.
	var labels := ["АСФАЛЬТ","ГРАВИЙ","СНЕГ","ГРЯЗЬ"]
	var label_z := [126.,64.,-16.,-96.]
	var inks := [Color("#dfe2df"),Color("#f0e9d1"),Color("#3e5867"),Color("#d3c5ac")]
	for type in labels.size():
		for side in [-1.,1.]:
			var label := Label3D.new()
			label.name = "SurfaceLabel_%d_%d"%[type,int(side)]
			label.text = labels[type]
			label.font_size = 64
			label.pixel_size = .023
			label.scale = Vector3(1.,2.30,1.)
			label.modulate = inks[type]
			label.outline_size = 2
			label.outline_modulate = Color("#26383b") if type!=SNOW else Color("#536975")
			label.position = Vector3(side*11.,.026,label_z[type])
			label.rotation_degrees = Vector3(-90.,0.,0.)
			label.no_depth_test = false
			add_child(label)
	# Perimeter safety stripe just inside the walls.
	for x in [-HALF_WIDTH+3.0,HALF_WIDTH-3.0]:
		_quad(float(x)-.16,float(x)+.16,-HALF_LENGTH+3.0,HALF_LENGTH-3.0,amber)
	for z in [-HALF_LENGTH+3.0,HALF_LENGTH-3.0]:
		_quad(-HALF_WIDTH+3.0,HALF_WIDTH-3.0,float(z)-.16,float(z)+.16,amber)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _mark_vertices
	arrays[Mesh.ARRAY_NORMAL] = _mark_normals
	arrays[Mesh.ARRAY_COLOR] = _mark_colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = .94
	var marks := MeshInstance3D.new()
	marks.name = "PaintedReferenceMarks"
	marks.mesh = mesh
	marks.material_override = mat
	marks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(marks)

func _boundary() -> void:
	# Four low, wide concrete walls: compact meshes, actual static contacts,
	# no invisible kill zone or progress limiter. All sides are closed.
	var concrete := _plain(Color("#707c7f"), .91)
	const WALL_H := .76
	const WALL_W := .52
	_solid_box("WestBoundary",Vector3(WALL_W,WALL_H,HALF_LENGTH*2.),Vector3(-HALF_WIDTH+WALL_W*.5,WALL_H*.5,0.),concrete,true)
	_solid_box("EastBoundary",Vector3(WALL_W,WALL_H,HALF_LENGTH*2.),Vector3(HALF_WIDTH-WALL_W*.5,WALL_H*.5,0.),concrete,true)
	_solid_box("NorthBoundary",Vector3(HALF_WIDTH*2.-2.*WALL_W,WALL_H,WALL_W),Vector3(0.,WALL_H*.5,-HALF_LENGTH+WALL_W*.5),concrete,true)
	_solid_box("SouthBoundary",Vector3(HALF_WIDTH*2.-2.*WALL_W,WALL_H,WALL_W),Vector3(0.,WALL_H*.5,HALF_LENGTH-WALL_W*.5),concrete,true)
