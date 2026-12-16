extends RefCounted

enum State { READY, GUARD, SWING, RECOIL, STAGGER, DOWN }
enum Cut { NORMAL, HEAVY, DASH, OPEN, RISING, DRAW, DELAYED_DRAW }
const LINK_TIME := {Cut.OPEN: 0.40, Cut.RISING: 0.23, Cut.HEAVY: 0.64,
	Cut.DRAW: 0.145, Cut.DELAYED_DRAW: 0.48}
const SHEATH := Vector2(-4, -87)
const GLINT_TIME := 0.19

const FLOOR := 417.0
const BLADE_LENGTH := 86.0
const PARRY_WINDOW := 0.12
const PARRY_REARM := 0.30
const ACTIVE := 0.145
const RECOVERY := 0.26

var x: float
var facing: float
var ink: Color
var health := 100.0
var max_health := 100.0
var max_posture := 100.0
var boss := false
var iaido := false
var start_extension := 0.0
var posture := 0.0
var state := State.READY
var age := 0.0
var duration := 0.0
var windup := 0.0
var windup_speed := 0.0
var cut := Cut.NORMAL
var followups: Array[Cut] = []
var low_guard := false
var spent := false
var guard_held := false
var parry_left := 0.0
var parry_lock := 0.0
var guard_rebound := 0.0
var posture_delay := 0.0
var velocity := 0.0
var move_speed := 235.0
var stride := 0.0
var step_weight := 0.0
var start_hand := Vector2(28, -83)
var start_angle := -0.58


func _init(at: float, direction: float, color: Color) -> void:
	x = at
	facing = direction
	ink = color


func enter(next: State, seconds := 0.0) -> void:
	start_extension = extension()
	start_hand = hand()
	start_angle = blade_angle()
	state = next
	if next != State.SWING:
		followups.clear()
	duration = seconds
	age = 0.0
	if next != State.GUARD:
		parry_left = 0.0


func defend() -> void:
	if state != State.READY and state != State.GUARD:
		return
	if state == State.READY:
		enter(State.GUARD)
	if parry_lock <= 0.0:
		parry_left = PARRY_WINDOW
	parry_lock = PARRY_REARM


func attack(preparation: float, style := Cut.NORMAL, approach_speed := 0.0) -> void:
	if state != State.READY and state != State.GUARD:
		return
	begin_cut(preparation, style, approach_speed)


func begin_cut(preparation: float, style: Cut, approach_speed: float) -> void:
	var recovery := 0.43 if style == Cut.HEAVY else RECOVERY
	enter(State.SWING, preparation + ACTIVE + recovery)
	windup = preparation
	windup_speed = approach_speed
	cut = style
	spent = false


func active() -> bool:
	return state == State.SWING and not spent and age >= windup and age <= windup + ACTIVE


func extension() -> float:
	if not iaido or state == State.GUARD:
		return 1.0
	if state == State.SWING and age >= windup:
		return smoothstep(0.0, 0.061, age - windup) * (1.0 - smoothstep(0.15, 0.34, age - windup))
	return start_extension * (1.0 - smoothstep(0.012, 0.106, age))


func link_cut() -> void:
	# A clash redirects the blade immediately. A miss or body hit follows through.
	var next: Cut = followups.pop_front()
	var remaining := maxf(0.0, windup + ACTIVE - age)
	begin_cut(remaining + LINK_TIME[next], next, 0.0)


func tick(dt: float, direction: float) -> void:
	age += dt
	parry_left = maxf(parry_left - dt, 0.0)
	parry_lock = maxf(parry_lock - dt, 0.0)
	guard_rebound = maxf(guard_rebound - dt, 0.0)
	posture_delay = maxf(posture_delay - dt, 0.0)
	if posture_delay <= 0.0:
		var regen := 21.0 * (0.25 + 0.75 * health / max_health) if boss else 21.0
		posture = maxf(posture - regen * dt, 0.0)
	if state == State.SWING and not followups.is_empty() and age >= windup + ACTIVE:
		link_cut()
	if duration > 0.0 and age >= duration:
		enter(State.READY)
	if state == State.READY and guard_held:
		enter(State.GUARD)
	elif state == State.GUARD and not guard_held and parry_left <= 0.0 and guard_rebound <= 0.0:
		enter(State.READY)

	var target := 0.0
	if state == State.READY:
		target = direction * move_speed
	elif state == State.GUARD:
		target = direction * (move_speed if boss else 94.0)
	elif state == State.SWING:
		if age < windup:
			target = facing * windup_speed
			if cut == Cut.DASH:
				target = facing * windup_speed if age >= windup - 0.19 else 0.0
		elif age < windup + 0.075:
			target = facing * 140.0
	if cut == Cut.DASH and state == State.SWING and age >= windup - 0.19:
		velocity = move_toward(velocity, target, 8500.0 * dt)
	else:
		velocity = move_toward(velocity, target, 1900.0 * dt)
	x = clampf(x + velocity * dt, 56.0, 944.0)
	stride += absf(velocity) * dt * 0.066
	step_weight = move_toward(step_weight, absf(target) / 235.0, dt * 8.0)


func pressure(amount: float) -> bool:
	posture = minf(posture + amount, max_posture)
	posture_delay = 1.85
	return posture >= max_posture


func break_stance() -> void:
	posture = 0.0
	enter(State.STAGGER, 1.5 if boss else 0.95)
	velocity = -facing * 170.0


func swing_progress() -> float:
	return clampf((age - windup) / ACTIVE, 0.0, 1.0)


func hand() -> Vector2:
	if iaido and state != State.GUARD:
		if state == State.SWING and age >= windup:
			return SHEATH.lerp(Vector2(50, -106), extension())
		return start_hand.lerp(SHEATH, smoothstep(0.012, 0.106, age))
	var rest := Vector2(28, -83)
	match state:
		State.GUARD:
			var raised := Vector2(43, -82) + Vector2(-9, -5) * guard_kick()
			if low_guard:
				raised = Vector2(23, -113)
			if parry_left > 0.0:
				return raised
			return start_hand.lerp(raised, smoothstep(0.0, 0.045, age))
		State.SWING:
			var loaded := Vector2(8, -128)
			var finish := Vector2(50, -68)
			match cut:
				Cut.HEAVY:
					loaded = Vector2(-11, -163)
					finish = Vector2(58, -55)
				Cut.DASH:
					loaded = Vector2(-12, -94 + 29 * crouch())
					finish = Vector2(60, -75)
				Cut.OPEN:
					loaded = Vector2(22, -134)
					finish = Vector2(21, -65)
				Cut.RISING:
					loaded = Vector2(5, -65)
					finish = Vector2(43, -136)
			if age < windup:
				return start_hand.lerp(loaded, load_progress())
			if age < windup + ACTIVE:
				return loaded.lerp(finish, swing_progress())
			return finish.lerp(rest, smoothstep(windup + ACTIVE, duration, age))
		State.RECOIL:
			return start_hand.lerp(Vector2(15, -96), smoothstep(0.0, 0.11, age))
		State.STAGGER, State.DOWN:
			return start_hand.lerp(Vector2(20, -56), smoothstep(0.0, 0.14, age))
	return start_hand.lerp(rest, smoothstep(0.0, 0.11, age))


func blade_angle() -> float:
	if iaido and state != State.GUARD:
		if state == State.SWING and age >= windup:
			return -0.20 - 0.70 * smoothstep(0.05, 0.13, age - windup)
		return lerpf(start_angle, -0.20, smoothstep(0.012, 0.106, age))
	match state:
		State.GUARD:
			if low_guard:
				return 1.63
			if parry_left > 0.0:
				return -1.78
			return lerpf(start_angle, -1.78, smoothstep(0.0, 0.045, age)) - 0.28 * guard_kick()
		State.SWING:
			var loaded := -2.23
			var finish := 0.90
			match cut:
				Cut.HEAVY:
					loaded = -2.64
					finish = 1.1
				Cut.DASH:
					loaded = -2.93
				Cut.OPEN:
					loaded = -1.96
					finish = 1.25
				Cut.RISING:
					loaded = 1.46
					finish = -1.55
			if age < windup:
				return lerpf(start_angle, loaded, load_progress())
			if age < windup + ACTIVE:
				var progress := swing_progress()
				return lerpf(loaded, finish, progress * progress * (3.0 - 2.0 * progress))
			return lerpf(finish, -0.58, smoothstep(windup + ACTIVE, duration, age))
		State.RECOIL:
			return lerpf(start_angle, -2.30, smoothstep(0.0, 0.13, age))
		State.STAGGER, State.DOWN:
			return lerpf(start_angle, 1.23, smoothstep(0.0, 0.15, age))
	return lerpf(start_angle, -0.58, smoothstep(0.0, 0.11, age))


func load_progress() -> float:
	return smoothstep(0.0, minf(0.27, windup * 0.8), age)


func crouch() -> float:
	if iaido and state == State.SWING:
		return 0.65 * smoothstep(windup - 0.31, windup - 0.05, age) * (1.0 - swing_progress())
	if state != State.SWING or cut != Cut.DASH:
		return 0.0
	return load_progress() * (1.0 - smoothstep(windup - 0.19, windup, age))


func guard_kick() -> float:
	return sin(PI * guard_rebound / 0.14)


func lean() -> float:
	match state:
		State.SWING:
			if iaido:
				return 12.0 * crouch() + 26.0 * extension()
			if cut == Cut.HEAVY:
				return lerpf(-24.0 * load_progress(), 22.0, swing_progress())
			if cut == Cut.DASH:
				return 17.0
			return lerpf(-9.0, 19.0, swing_progress())
		State.RECOIL, State.STAGGER:
			return -17.0 * smoothstep(0.0, 0.10, age)
		State.DOWN:
			return -72.0 * smoothstep(0.0, 0.22, age)
	return 0.0


func fall() -> float:
	return absf(lean()) * 1.3 if state == State.DOWN else 0.0


func hip() -> Vector2:
	return world(Vector2(-2 + lean() * 0.22, -55 + fall() * 0.39 + 14 * crouch()))


func shoulder() -> Vector2:
	return world(Vector2(lean(), -111 + fall() + 26 * crouch()))


func head() -> Vector2:
	return world(Vector2(lean() + 4, -138 + fall() * 1.2 + 26 * crouch()))


func world(local: Vector2) -> Vector2:
	return Vector2(x + local.x * facing, FLOOR + local.y)


func blade() -> PackedVector2Array:
	var grip := hand()
	var direction := Vector2.from_angle(blade_angle())
	var length := lerpf(9.0, BLADE_LENGTH, extension())
	return PackedVector2Array([world(grip + direction * 9.0), world(grip + direction * length)])


func body() -> PackedVector2Array:
	return PackedVector2Array([head(), hip()])
