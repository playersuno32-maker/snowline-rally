extends Camera3D
## One third-person camera. Stable world up, continuous wrapped yaw, and
## bounded anchor lag; no switching between cameras or effect-driven shake.
const BASE_DISTANCE := 6.1
const BASE_HEIGHT := 2.65
const LOOK_HEIGHT := .80
const MAX_LAG := .58
const WORLD_LAYER := 1
var target: Node3D
var _heading := 0.0
var _anchor := Vector3.ZERO
var _distance := BASE_DISTANCE
var _height := BASE_HEIGHT
var _initialized := false

func setup(vehicle: Node3D) -> void:
	target = vehicle
	near = .09
	far = 850.
	fov = 64.
	make_current()
	snap_to_target()

func _vehicle_yaw() -> float:
	var forward := -target.global_basis.z
	# Vehicle's local -Z remains the nose, even when reversing/sliding.
	# Never derive heading from near-zero/noisy velocity at rest.
	if Vector2(forward.x,forward.z).length_squared() < .00001:
		return _heading
	return atan2(-forward.x,-forward.z)

func _forward() -> Vector3:
	return -Basis(Vector3.UP,_heading).z

func _speed() -> float:
	if target.has_method("speed_kmh"):
		return absf(float(target.call("speed_kmh")))
	return 0.

func snap_to_target() -> void:
	if not is_instance_valid(target):
		return
	_heading = _vehicle_yaw()
	_anchor = target.global_position
	_distance = BASE_DISTANCE
	_height = BASE_HEIGHT
	_initialized = true
	fov = 64.
	_place_camera(0.)

func _process(delta: float) -> void:
	if not is_instance_valid(target):
		return
	if not _initialized or _anchor.distance_to(target.global_position) > 12.:
		snap_to_target()
		return
	# Frame-rate-independent exponential filters. Camera rotates about a
	# nearby anchor rather than following a lagging Cartesian point through
	# the vehicle when the driver changes heading sharply.
	var dt := clampf(delta,0.,.10)
	_heading = lerp_angle(_heading,_vehicle_yaw(),1.-exp(-8.0*dt))
	_anchor = _anchor.lerp(target.global_position,1.-exp(-16.*dt))
	var offset := _anchor-target.global_position
	if offset.length() > MAX_LAG:
		_anchor = target.global_position+offset.normalized()*MAX_LAG
	var speed_ratio := clampf(_speed()/110.,0.,1.)
	_distance = lerpf(_distance,BASE_DISTANCE+.64*speed_ratio,1.-exp(-5.0*dt))
	_height = lerpf(_height,BASE_HEIGHT+.22*speed_ratio,1.-exp(-5.0*dt))
	fov = lerpf(fov,64.+4.*speed_ratio,1.-exp(-4.0*dt))
	_place_camera(speed_ratio)

func _ray_hit(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from,to,WORLD_LAYER)
	if target is CollisionObject3D:
		q.exclude = [target.get_rid()]
	q.collide_with_areas = false
	q.hit_from_inside = false
	return get_world_3d().direct_space_state.intersect_ray(q)

func _place_camera(speed_ratio: float) -> void:
	var forward := _forward()
	var actual := target.global_position
	var pivot := actual+Vector3.UP*LOOK_HEIGHT
	var look := _anchor+Vector3.UP*LOOK_HEIGHT+forward*(.15+.82*speed_ratio)
	var desired := _anchor-forward*_distance+Vector3.UP*_height
	# Use a camera-center clearance along actual world static geometry.
	# Normally the ray stays above this pad's low walls; if blocked by a
	# future obstacle choose a raised view or shorten on the same orbit.
	var hit := _ray_hit(pivot,desired)
	if not hit.is_empty():
		var direction := (desired-pivot).normalized()
		var distance := pivot.distance_to(hit.position)
		if distance < 3.2:
			var raised := desired+Vector3.UP*1.75
			var raised_hit := _ray_hit(pivot,raised)
			if raised_hit.is_empty():
				desired = raised
			else:
				# Keep the camera safely above the car, never inside its
				# body, when the normal chase arm has no usable room.
				desired = actual+Vector3.UP*3.7-forward*.18
		else:
			desired = pivot+direction*maxf(3.0,distance-.28)
	desired.y = maxf(desired.y,actual.y+1.5)
	look_at_from_position(desired,look,Vector3.UP)
