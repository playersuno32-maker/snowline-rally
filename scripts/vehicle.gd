extends CharacterBody3D
## Snowline Rally stage 1: ground-pivot arcade AWD with actual shape contact.
## Signed gear selection is independent of brake. No timers/UI/save state.
signal impacted(speed_loss_mps:float)

const Visual = preload("res://scripts/vehicle_visual.gd")
const WHEELBASE:=2.58
const MAX_FORWARD:=37.5
const MAX_REVERSE:=10.0
const ENGINE_ACCEL:=7.8
const BRAKE_ACCEL:=13.2
const GRAVITY:=18.0
const GEAR_THRESHOLD:=.45
var _throttle:=0.0
var _brake:=0.0
var _steer_input:=0.0
var _handbrake:=false
var _want_reverse:=false
var _reverse:=false
var _steer_angle:=0.0
var _signed_speed:=0.0
var _slip:=0.0
var _visual:Node3D
var _built:=false
var _impact_cooldown:=0.0

func _ready()->void:
	if _built:return
	_built=true
	collision_layer=2; collision_mask=1
	floor_snap_length=.22
	floor_max_angle=deg_to_rad(42.)
	safe_margin=.012
	var collider:=CollisionShape3D.new()
	collider.name="VehicleBodyContact"
	var shape:=BoxShape3D.new();shape.size=Vector3(1.95,1.31,4.23)
	collider.shape=shape;collider.position.y=.655
	add_child(collider)
	_visual=Visual.new();_visual.name="RallyCarVisual";add_child(_visual)

func set_controls(throttle:float,brake:float,steering:float,handbrake:bool,reverse_requested:bool)->void:
	_throttle=clampf(throttle,0.,1.)
	_brake=clampf(brake,0.,1.)
	_steer_input=clampf(steering,-1.,1.)
	_handbrake=handbrake
	_want_reverse=reverse_requested

func speed_kmh()->float:
	return Vector2(velocity.x,velocity.z).length()*3.6

func is_reverse()->bool:return _reverse

func signed_speed_mps()->float:return _signed_speed
func slip_speed_mps()->float:return _slip

func reset_motion()->void:
	velocity=Vector3.ZERO
	_signed_speed=0.;_slip=0.;_steer_angle=0.
	_reverse=false;_want_reverse=false;_impact_cooldown=0.
	set_controls(0.,0.,0.,false,false)
	if is_instance_valid(_visual):_visual.reset_state()

func _physics_process(dt:float)->void:
	var planar:=Vector3(velocity.x,0.,velocity.z)
	var fwd:Vector3=-global_transform.basis.z.normalized()
	var right:Vector3=global_transform.basis.x.normalized()
	var forward_speed:=planar.dot(fwd)
	var lateral:=planar.dot(right)
	var old_speed:=forward_speed
	var planar_speed:=planar.length()
	# Never select another gear while moving. An explicit request remains
	# pending until near-stop, so the driver can brake and select reverse.
	if planar_speed<GEAR_THRESHOLD:
		if _reverse!=_want_reverse:
			_reverse=_want_reverse
			forward_speed=0.;lateral=0.;planar=Vector3.ZERO
	# Both pedals can be used at once; braking always takes precedence.
	var limit:=MAX_REVERSE if _reverse else MAX_FORWARD
	var gear:float=-1. if _reverse else 1.
	if _brake>.01:
		forward_speed=move_toward(forward_speed,0.,BRAKE_ACCEL*_brake*dt)
		lateral=move_toward(lateral,0.,5.*_brake*dt)
	elif _throttle>.005:
		var torque:=clampf(1.-absf(forward_speed)/limit,.06,1.)
		var accel:=ENGINE_ACCEL*(.48+.52*torque)*_throttle*(.57 if _reverse else 1.)
		if _handbrake:accel*=.42
		forward_speed=clampf(forward_speed+gear*accel*dt,-MAX_REVERSE,MAX_FORWARD)
		if forward_speed*gear>limit:forward_speed=gear*limit
	else:
		forward_speed=move_toward(forward_speed,0.,(.80+.025*absf(forward_speed))*dt)
	# Rolling/aerodynamic resistance; an actual handbrake adds rear-dominant
	# traction loss and longitudinal drag, not just a visual animation.
	var drag:=.10+.0013*forward_speed*forward_speed
	if _handbrake:drag+=4.8
	forward_speed=move_toward(forward_speed,0.,drag*dt)
	planar=fwd*forward_speed+right*lateral
	var scaler:=smoothstep(2.,MAX_FORWARD,absf(forward_speed))
	var max_steer:=lerpf(.53,.105,scaler)
	var target_angle:=_steer_input*max_steer
	_steer_angle=lerpf(_steer_angle,target_angle,1.-exp(-12.*dt))
	var yaw_rate:=clampf(forward_speed*tan(_steer_angle)/WHEELBASE,-1.55,1.55)
	if _handbrake:yaw_rate*=1.26
	rotation.y-=yaw_rate*dt
	# Preserve world momentum while yaw changes. The tyres then recover
	# lateral grip progressively. Handbrake lowers rear-dominant grip and
	# produces real velocity/heading difference in the horizontal plane.
	fwd=-global_transform.basis.z.normalized();right=global_transform.basis.x.normalized()
	forward_speed=planar.dot(fwd)
	lateral=planar.dot(right)
	var lateral_grip:=1.45 if _handbrake else 8.8
	if _brake>.1 and not _handbrake:lateral_grip=9.8
	lateral*=exp(-lateral_grip*dt)
	planar=fwd*forward_speed+right*lateral
	if planar.length()<.025 and _throttle<=.005:planar=Vector3.ZERO
	velocity.x=planar.x;velocity.z=planar.z
	velocity.y=velocity.y-GRAVITY*dt if not is_on_floor() else -1.05
	var pre_velocity:=Vector3(velocity.x,0.,velocity.z)
	move_and_slide()
	_impact_cooldown=maxf(0.,_impact_cooldown-dt)
	for i in get_slide_collision_count():
		var hit:=get_slide_collision(i)
		var n:=hit.get_normal()
		if absf(n.y)<.60:
			var normal_speed:=maxf(0.,-pre_velocity.dot(n))
			if normal_speed>1.9 and _impact_cooldown<=0.:
				impacted.emit(normal_speed)
				_impact_cooldown=.28
	_signed_speed=Vector3(velocity.x,0.,velocity.z).dot(fwd)
	_slip=Vector3(velocity.x,0.,velocity.z).dot(right)
	if is_instance_valid(_visual):
		_visual.drive(dt,_signed_speed,_steer_angle,_slip,(_signed_speed-old_speed)/maxf(dt,.0001),_brake>.05 or _handbrake)
