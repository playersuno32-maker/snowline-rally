extends Node3D
## Flat vehicle-control test pad only. No race, checkpoints, surface switching,
## lap rules or progress. Visual asphalt and actual ground collider coincide.
const HALF_WIDTH := 110.0
const HALF_LENGTH := 160.0
const GROUND_LAYER := 1
const SPAWN := Vector3.ZERO
var ground: StaticBody3D
var _mark_vertices := PackedVector3Array()
var _mark_colors := PackedColorArray()
var _mark_normals := PackedVector3Array()
var _built := false

func _ready() -> void:
	build()

func spawn_transform() -> Transform3D:
	return Transform3D(Basis.IDENTITY, SPAWN)

func build() -> void:
	if _built:
		return
	_built = true
	# The single broad plane has exact y=0 top of a solid static box.
	ground = _solid_box("FlatGround", Vector3(HALF_WIDTH*2.0, .45, HALF_LENGTH*2.0), Vector3(0.0,-.225,0.0), _asphalt_material(), true)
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

func _asphalt_material() -> ShaderMaterial:
	# Low-cost procedural color grain, world-space rather than a stretched
	# texture. No normal displacement: contact is genuinely the flat pad.
	var material := ShaderMaterial.new()
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode diffuse_lambert;
varying vec3 wp;
float hash2(vec2 p) {
 return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);
}
float smooth_noise(vec2 p) {
 vec2 i=floor(p), f=fract(p);
 f=f*f*(3.0-2.0*f);
 return mix(mix(hash2(i),hash2(i+vec2(1.0,0.0)),f.x),
  mix(hash2(i+vec2(0.0,1.0)),hash2(i+vec2(1.0,1.0)),f.x),f.y);
}
void vertex() {
 wp=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
}
void fragment() {
 vec2 p=wp.xz;
 float coarse=smooth_noise(p*.83);
 float grain=hash2(floor(p*38.0));
 float visible_grain=1.0-smoothstep(0.015,0.065,max(length(dFdx(p)),length(dFdy(p))));
 float brightness=0.95+0.045*(coarse-0.5)+0.075*(grain-0.5)*visible_grain;
 vec3 base=OUTPUT_IS_SRGB?vec3(0.22,0.25,0.26):vec3(0.040,0.051,0.055);
 ALBEDO=base*brightness;
 ROUGHNESS=0.93;
 SPECULAR=0.12;
}
"""
	material.shader = shader
	return material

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
	var chalk := Color("#cdd6d7")
	var pale := Color("#a5b3b4")
	var amber := Color("#c69a43")
	# Straight marks are distance/heading cues, not a defined race route.
	for z in range(-135, 136, 10):
		_quad(-.09,.09,float(z)-2.0,float(z)+2.0,chalk)
	for x in [-7.0, 7.0, -18.0, 18.0]:
		_quad(float(x)-.075,float(x)+.075,-137.,137.,pale)
	for z in range(-120, 121, 20):
		# Meter-scale transverse marks support speed perception during
		# steering, braking, and reverse. Broad area remains unobstructed.
		_quad(-18.0,-15.5,float(z)-.07,float(z)+.07,pale)
		_quad(15.5,18.0,float(z)-.07,float(z)+.07,pale)
	# Secondary grid reference in lateral portion of broad flat area.
	for x in range(-80, 81, 20):
		if absi(x) < 20:
			continue
		for z in range(-120, 121, 20):
			_quad(float(x)-.07,float(x)+.07,float(z)-.7,float(z)+.7,pale)
			_quad(float(x)-.7,float(x)+.7,float(z)-.07,float(z)+.07,pale)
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
