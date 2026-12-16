extends Node2D

const Fighter = preload("res://fighter.gd")
const Combat = preload("res://combat.gd")
const ImpactAudio = preload("res://impact_audio.gd")
const COOL := Color("#9ce6df")
const WARM := Color("#efad83")
const PAPER := Color("#e7f1ec")
const MUTED := Color("#94aab1")
const POSTURE := Color("#ffd084")
const COMBO_LIGHT := Color("#43ddff")
const HEAVY_LIGHT := Color("#ff6347")
const DASH_LIGHT := Color("#cb92ff")
const MESSAGES := ["受击", "格挡", "精准弹反", "架势崩溃"]
const HITSTOP := [0.035, 0.050, 0.083, 0.100]
const SHAKE := [3.0, 2.2, 4.0, 5.0]
const PLAYER_WINDUP := 0.19
const GUARD_BUFFER := 0.10
const DASH_RANGE := 250.0
const RETREAT_GAP := 235.0
const RETREAT_LIMIT := 0.85
const REST_TIME := 0.95
const Cut = Fighter.Cut
const ROUTINES := [
	[Cut.DASH, Cut.OPEN, Cut.RISING, Cut.HEAVY],
	[Cut.DASH, Cut.HEAVY, Cut.OPEN, Cut.RISING, Cut.HEAVY],
	[Cut.DASH, Cut.OPEN, Cut.RISING, Cut.OPEN, Cut.RISING, Cut.HEAVY],
]
enum Phase { APPROACH, ATTACK, OPENING, RETREAT, REST }
const IAIDO_ROUTINES := [
	[Cut.DRAW],
	[Cut.DRAW, Cut.DRAW],
	[Cut.DRAW, Cut.DRAW, Cut.DELAYED_DRAW, Cut.DRAW, Cut.DRAW],
]
const FROST := Color("#b4ceff")
var second_boss := true
var iaido_impact := false
var cue := AudioStreamPlayer.new()
var phase := Phase.APPROACH
var phase_left := 0.0
var routine := 0
var replies := 0
var heavy_impact := false
var dash_impact := false
var dash_poses: Array[PackedVector2Array] = []
var heavy_edges: Array[PackedVector2Array] = []

var player: Fighter
var rival: Fighter
var audio: ImpactAudio
var ui_font := SystemFont.new()
var attack_buffer := 0.0
var guard_buffer := 0.0
var freeze := 0.0
var impact_time := 0.0
var impact_at := Vector2.ZERO
var impact_kind := Combat.Kind.HIT
var started := false
var debug := false
var player_trail: Array[Vector2] = []
var rival_trail: Array[Vector2] = []
var stage := Node2D.new()


func _ready() -> void:
	ui_font.font_names = PackedStringArray(["Microsoft YaHei", "Noto Sans CJK SC",
		"PingFang SC", "SimHei"])
	add_child(stage)
	stage.draw.connect(draw_stage)
	audio = ImpactAudio.new()
	audio.volume_db = -7.0
	add_child(audio)
	add_child(cue)
	cue.stream = audio.sounds[1]
	cue.volume_db = -16
	cue.pitch_scale = 2.1
	reset_duel()


func reset_duel() -> void:
	player = Fighter.new(365.0, 1.0, COOL)
	rival = Fighter.new(635.0, -1.0, WARM)
	rival.move_speed = 325.0
	rival.boss = true
	rival.iaido = second_boss
	if rival.iaido:
		rival.start_hand = Fighter.SHEATH
		rival.start_angle = -0.2
		rival.ink = FROST
	rival.max_health = 190.0 if second_boss else 240.0
	rival.health = rival.max_health
	rival.max_posture = 80.0 if second_boss else 150.0
	iaido_impact = false
	cue.stop()
	audio.stop()
	routine = 0
	phase = Phase.APPROACH
	phase_left = 0.0
	replies = 0
	heavy_impact = false
	dash_impact = false
	dash_poses.clear()
	heavy_edges.clear()
	audio.pitch_scale = 1.0
	attack_buffer = 0.0
	guard_buffer = 0.0
	freeze = 0.0
	impact_time = 0.0
	started = false
	player_trail.clear()
	rival_trail.clear()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_1, KEY_2:
				second_boss = event.physical_keycode == KEY_2
				reset_duel()
			KEY_R:
				reset_duel()
			KEY_F1:
				debug = not debug
			KEY_J:
				attack_buffer = 0.14
				guard_buffer = 0.0
				started = true
			KEY_K:
				guard_buffer = GUARD_BUFFER
				attack_buffer = 0.0
				started = true


func _physics_process(dt: float) -> void:
	impact_time = maxf(impact_time - dt, 0.0)
	if freeze > 0.0:
		freeze -= dt
		return
	if player.health <= 0.0 or rival.health <= 0.0:
		fade_traces()
		player.tick(dt, 0.0)
		rival.tick(dt, 0.0)
		return
	var direction := float(Input.is_physical_key_pressed(KEY_D)
		or Input.is_physical_key_pressed(KEY_RIGHT)) - float(Input.is_physical_key_pressed(KEY_A)
		or Input.is_physical_key_pressed(KEY_LEFT))
	if direction != 0.0:
		started = true
	if not started:
		return

	face_opponent(player, rival)
	face_opponent(rival, player)
	player.guard_held = Input.is_physical_key_pressed(KEY_K)
	player.low_guard = rival.state == Fighter.State.SWING and rival.cut == Fighter.Cut.RISING
	if player.state in [Fighter.State.READY, Fighter.State.GUARD]:
		if guard_buffer > 0.0:
			player.defend()
			guard_buffer = 0.0
		elif attack_buffer > 0.0 and not (player.guard_rebound > 0.0 and rival.state == Fighter.State.SWING):
			player.attack(PLAYER_WINDUP)
			attack_buffer = 0.0
	guard_buffer = maxf(guard_buffer - dt, 0.0)
	attack_buffer = maxf(attack_buffer - dt, 0.0)
	var rival_direction := enemy_intent(dt)
	var player_edge := player.blade()
	var rival_edge := rival.blade()
	var player_body := player.body()
	var rival_body := rival.body()
	var gap_before := rival.x - player.x
	player.tick(dt, direction)
	var previous_age := rival.age
	rival.tick(dt, rival_direction)
	if rival.iaido and rival.state == Fighter.State.SWING:
		var cue_time := rival.windup - Fighter.GLINT_TIME
		if (previous_age < cue_time or rival.age < previous_age) and rival.age >= cue_time:
			cue.play()
	if rival.state == Fighter.State.SWING and rival.cut == Fighter.Cut.DASH and gap_before >= 65.0:
		if rival.x - player.x <= 65.0 and player.x <= 879.0:
			rival.x = player.x + 65.0
			rival.velocity = 0.0
	separate_fighters()
	update_trail(player, player_trail)
	update_trail(rival, rival_trail)
	if rival.state == Fighter.State.SWING and rival.cut == Cut.DASH and rival.age >= rival.windup - 0.19 and not rival.spent:
		dash_poses.append(PackedVector2Array([rival.head(), rival.shoulder(), rival.hip(),
			rival.world(Vector2(0, 0)), rival.world(rival.hand())]))
		if dash_poses.size() > 30:
			dash_poses.pop_front()
	elif rival.cut == Cut.HEAVY and rival.active():
		heavy_edges.append(rival.blade())
	else:
		fade_traces()

	var player_hit := Combat.contact(player, rival, player_edge, rival_edge, rival_body)
	var rival_hit := Combat.contact(rival, player, rival_edge, player_edge, player_body)
	if not player_hit.is_empty() and (rival_hit.is_empty() or player_hit.t <= rival_hit.t):
		impact(player, rival, player_hit)
	elif not rival_hit.is_empty():
		impact(rival, player, rival_hit)


func face_opponent(actor: Fighter, opponent: Fighter) -> void:
	if actor.state in [Fighter.State.READY, Fighter.State.GUARD]:
		actor.facing = signf(opponent.x - actor.x)


func enemy_intent(dt: float) -> float:
	var gap := rival.x - player.x
	if phase == Phase.ATTACK:
		if rival.state == Fighter.State.SWING:
			# Follow a retreating player without changing the order or timing of cuts.
			if rival.cut != Cut.DASH:
				rival.windup_speed = clampf((gap - 88.0) * 5.0, 0.0, 245.0)
			return 0.0
		begin_opening()
	if phase == Phase.OPENING:
		phase_left -= dt
		if phase_left > 0.0 and replies < 2:
			return 0.0
		if rival.state != Fighter.State.READY:
			return 0.0
		phase = Phase.RETREAT
		phase_left = RETREAT_LIMIT
		rival.guard_held = not second_boss
	if second_boss and phase in [Phase.RETREAT, Phase.REST]:
		rival.guard_held = gap < 145.0 and player.state == Fighter.State.SWING
	if phase == Phase.RETREAT:
		phase_left -= dt
		if gap < RETREAT_GAP and rival.x < 943.0 and phase_left > 0.0:
			return -rival.facing
		phase = Phase.REST
		phase_left = REST_TIME
		routine = (routine + 1) % (IAIDO_ROUTINES.size() if second_boss else ROUTINES.size())
		rival.velocity = 0.0
		player.posture_delay = 0.0
	if phase == Phase.REST:
		phase_left -= dt
		if phase_left > 0.0:
			return 0.0
		phase = Phase.APPROACH
		rival.guard_held = false
	if rival.state != Fighter.State.READY:
		return 0.0
	if gap > (125.0 if second_boss else DASH_RANGE):
		return rival.facing * 0.8
	phase = Phase.ATTACK
	var sequence: Array = IAIDO_ROUTINES[routine] if second_boss else ROUTINES[routine]
	if second_boss:
		rival.attack(0.82 if routine == 0 else 0.58, sequence[0])
	else:
		rival.attack(0.62, sequence[0], clampf((gap - 90.0) / 0.19, 0.0, 890.0))
	rival.followups.assign(sequence.slice(1))
	return 0.0


func begin_opening() -> void:
	rival.guard_held = false
	phase = Phase.OPENING
	phase_left = 0.48 if second_boss else 1.0
	replies = 0

func separate_fighters() -> void:
	var gap := rival.x - player.x
	var half_gap := 30.0 if second_boss else 21.5
	if gap >= half_gap * 2:
		return
	var middle := clampf((player.x + rival.x) * 0.5, 56 + half_gap, 944 - half_gap)
	player.x = middle - half_gap
	rival.x = middle + half_gap


func update_trail(actor: Fighter, trail: Array[Vector2]) -> void:
	if actor.active():
		trail.push_back(actor.blade()[1])
		if trail.size() > (16 if actor.cut == Fighter.Cut.HEAVY else 10):
			trail.pop_front()
	elif not trail.is_empty():
		trail.pop_front()


func impact(attacker: Fighter, defender: Fighter, result: Dictionary) -> void:
	heavy_impact = attacker.cut == Cut.HEAVY
	dash_impact = attacker.cut == Cut.DASH
	iaido_impact = attacker.iaido
	impact_kind = Combat.resolve(attacker, defender, result.kind)
	if attacker == rival:
		if rival.state != Fighter.State.SWING:
			begin_opening()
		elif impact_kind in [Combat.Kind.PARRY, Combat.Kind.BLOCK]:
			rival_trail.clear()
	elif impact_kind == Combat.Kind.BREAK and rival.state == Fighter.State.STAGGER:
		begin_opening()
	elif phase == Phase.OPENING and impact_kind == Combat.Kind.HIT:
		replies += 1
	impact_at = result.at
	impact_time = 0.59
	freeze = HITSTOP[impact_kind]
	if heavy_impact:
		freeze += 0.044
	audio.pitch_scale = 0.66 if heavy_impact else (1.18 if dash_impact else 1.0)
	if iaido_impact:
		audio.pitch_scale = 1.38 if impact_kind != Combat.Kind.BREAK else 0.85
	audio.strike(impact_kind)


func _process(_dt: float) -> void:
	queue_redraw()
	stage.queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(0, 0, 1000, 560), Color("#111b26"))
	draw_circle(Vector2(740, 203), 77, Color("#1c3039"), true, -1, true)
	draw_circle(Vector2(740, 203), 64, Color("#acc4be"), true, -1, true)
	draw_circle(Vector2(722, 188), 61, Color("#111b26"), true, -1, true)
	draw_colored_polygon(PackedVector2Array([Vector2(0, 365), Vector2(160, 239),
		Vector2(269, 326), Vector2(382, 267), Vector2(540, 345), Vector2(755, 276),
		Vector2(1000, 344), Vector2(1000, 417), Vector2(0, 417)]), Color("#192c37"))
	draw_colored_polygon(PackedVector2Array([Vector2(0, 346), Vector2(171, 318),
		Vector2(310, 387), Vector2(592, 367), Vector2(818, 326), Vector2(1000, 374),
		Vector2(1000, 417), Vector2(0, 417)]), Color("#1e3440"))
	draw_rect(Rect2(0, 417, 1000, 143), Color("#101820"))
	draw_line(Vector2(0, 417), Vector2(1000, 417), Color("#496069"), 2)
	for i in range(20):
		var x := float(i * 52)
		draw_line(Vector2(x, 423), Vector2(x + 30, 423), Color("#23353f"))


func draw_stage() -> void:
	var elapsed := 0.59 - impact_time
	var shake := Vector2(sin(elapsed * 180.0), cos(elapsed * 141.0))
	shake *= float(SHAKE[impact_kind]) * maxf(1.0 - elapsed / 0.15, 0.0)
	if heavy_impact:
		shake *= Vector2(0.8, 1.95)
	elif dash_impact:
		shake *= Vector2(1.8, 0.55)
	stage.draw_set_transform(shake)
	draw_dash_wake()
	draw_heavy_sweep()
	draw_trail(player_trail, COOL)
	if heavy_edges.is_empty():
		draw_trail(rival_trail, rival.ink)
	draw_warning()
	draw_fighter(player)
	draw_fighter(rival)
	if second_boss:
		draw_iaido(elapsed)
	if impact_time > 0.0:
		draw_impact(elapsed)
	stage.draw_set_transform(Vector2.ZERO)
	draw_hud()


func fade_traces() -> void:
	if not dash_poses.is_empty():
		dash_poses.pop_front()
	if not heavy_edges.is_empty():
		heavy_edges.pop_front()


func draw_dash_wake() -> void:
	if dash_poses.is_empty():
		return
	var fade := minf(1.0, dash_poses.size() / 12.0)
	var last_x := rival.x
	for i in range(dash_poses.size() - 1, -1, -1):
		var pose := dash_poses[i]
		if pose[3].x - last_x < 30.0:
			continue
		last_x = pose[3].x
		var tint := Color(DASH_LIGHT, fade * (0.08 + 0.28 * i / dash_poses.size()))
		stage.draw_circle(pose[0], 13, tint, false, 3, true)
		limb(pose[4], pose[1], pose[2], tint, 6)
		limb(pose[3] + Vector2(-21, 0), pose[2], pose[3] + Vector2(29, 0), tint, 4)
	var span := maxf(0.0, dash_poses.front()[3].x - rival.x)
	for i in range(6):
		var origin := rival.world(Vector2(-10, -127 + i * 21))
		var length := span * (0.56 + 0.18 * (i % 3))
		stage.draw_line(origin, origin + Vector2(length, 4), Color(DASH_LIGHT, fade * 0.48), 1.5, true)
	for i in range(10):
		var dust := rival.world(Vector2(-22 - span * i / 10, -3 - (i * 7 % 17)))
		stage.draw_line(dust, dust + Vector2(6 + i, -i * 0.45), Color(DASH_LIGHT, fade * 0.63), 2, true)


func draw_heavy_sweep() -> void:
	for i in range(1, heavy_edges.size()):
		var a := heavy_edges[i - 1]
		var b := heavy_edges[i]
		if a[1] == b[1]:
			continue
		var strength := float(i) / heavy_edges.size() * minf(1.0, heavy_edges.size() / 7.0)
		var width := strength * 0.54
		var previous_width := width * (i - 1.0) / i
		stage.draw_colored_polygon(PackedVector2Array([a[1], b[1],
			b[1].lerp(b[0], width), a[1].lerp(a[0], previous_width)]), Color(HEAVY_LIGHT, strength * 0.48))
		stage.draw_line(a[1], b[1], Color(HEAVY_LIGHT, strength * 0.42), 12 * strength, true)
		stage.draw_line(a[1], b[1], Color("#ffca92", strength), 3.0, true)


func draw_trail(trail: Array[Vector2], tint: Color) -> void:
	for i in range(1, trail.size()):
		var strength := float(i) / trail.size()
		stage.draw_line(trail[i - 1], trail[i], Color(tint, strength * 0.45),
			strength * 6.0, true)


func draw_warning() -> void:
	if rival.state != Fighter.State.SWING or rival.age >= rival.windup or player.health <= 0:
		return
	var progress := rival.age / rival.windup
	var flash := smoothstep(rival.windup - 0.065, rival.windup - 0.025, rival.age)
	var center := rival.world(Vector2(0, -123))
	match rival.cut:
		Fighter.Cut.OPEN, Fighter.Cut.RISING:
			warning_arc(center, 108, -2.24, -0.72, COMBO_LIGHT, progress, flash)
			if rival.cut == Fighter.Cut.OPEN:
				warning_arc(center, 120, -2.04, -0.52, COMBO_LIGHT, progress, flash)
		Fighter.Cut.HEAVY:
			warning_arc(center, 117, -2.52, -0.35, HEAVY_LIGHT, progress, flash)
		Fighter.Cut.DASH:
			warning_arc(rival.world(Vector2(8, -197)), 153, 2.04, 1.02, DASH_LIGHT, progress, flash)


func warning_arc(center: Vector2, radius: float, start: float, end: float,
		tint: Color, progress: float, flash: float) -> void:
	# Sweep toward the player. The bright edge reaches the end as the swing begins.
	var tip := lerpf(end, start, 0.22 + 0.78 * progress)
	stage.draw_arc(center, radius, start, end, 48, Color(tint, 0.32), 2.0, true)
	stage.draw_arc(center, radius, tip, end, 48, Color(tint, 0.13), 15.0, true)
	stage.draw_arc(center, radius, tip, end, 48, Color(tint, 0.36), 8.0, true)
	stage.draw_arc(center, radius, tip, end, 48, tint.lerp(Color.WHITE, flash), 3.0, true)
	var spark := center + Vector2.from_angle(tip) * radius
	stage.draw_circle(spark, 5.0 + flash * 5.0, Color(tint, 0.4), true, -1, true)
	stage.draw_circle(spark, 2.5 + flash * 2.0, Color.WHITE, true, -1, true)


func draw_iaido(elapsed: float) -> void:
	if rival.state == Fighter.State.SWING and not rival.spent:
		var left := rival.windup - rival.age
		if left > 0 and left <= Fighter.GLINT_TIME:
			var p := 1.0 - left / Fighter.GLINT_TIME
			var mouth := rival.world(Fighter.SHEATH + Vector2(9, -2))
			var size := 9.0 + 18.0 * sin(p * PI)
			stage.draw_circle(mouth, size * 0.72, Color(FROST, 0.25), true, -1, true)
			for axis in [Vector2.RIGHT, Vector2(0.27, -0.65)]:
				var ray: Vector2 = axis * size
				var width := ray.orthogonal().normalized() * 2.7
				stage.draw_colored_polygon(PackedVector2Array([mouth - ray, mouth + width,
					mouth + ray, mouth - width]), Color.WHITE)
	if iaido_impact and elapsed < 0.16:
		var power := 1.0 - elapsed / 0.16
		var span := Vector2(100, 22) * power
		stage.draw_line(impact_at - span, impact_at + span, Color(FROST, power * 0.38), 7, true)
		stage.draw_line(impact_at - span, impact_at + span, Color(Color.WHITE, power), 2, true)


func draw_iaido_outfit(actor: Fighter, head: Vector2, hip: Vector2, shoulder: Vector2) -> void:
	var indigo := Color("#43537c")
	var rim := head + Vector2(0, -2)
	stage.draw_colored_polygon(PackedVector2Array([rim + Vector2(-31, 4),
		rim + Vector2(4, -18), rim + Vector2(31, -4)]), indigo)
	stage.draw_line(rim + Vector2(-31, 4), rim + Vector2(31, -4), FROST, 2, true)
	stage.draw_colored_polygon(PackedVector2Array([shoulder + Vector2(-7, 0),
		shoulder + Vector2(9, -3), hip + Vector2(30, 27), hip + Vector2(3, 23),
		hip + Vector2(-24, 29)]), indigo)
	var mouth := actor.world(Fighter.SHEATH) + Vector2(0, actor.fall() * 0.55)
	var end := mouth + Vector2(81, 17)
	stage.draw_line(mouth, end, Color("#182237"), 8, true)
	stage.draw_line(mouth, end, FROST, 1.4, true)
	stage.draw_line(end, end - Vector2(6, 1), POSTURE, 6, true)
	limb(shoulder, shoulder.lerp(mouth, 0.6) + Vector2(19, 4), mouth, FROST.darkened(0.25), 5)


func draw_fighter(actor: Fighter) -> void:
	var fall := actor.fall()
	var hip := actor.hip()
	var shoulder := actor.shoulder()
	var head := actor.head()
	var hand := actor.world(actor.hand())
	if actor.state == Fighter.State.DOWN:
		hand = actor.world(actor.hand() + Vector2(actor.lean() * 0.48, fall * 0.55))
	var step := sin(actor.stride) * 25.0 * actor.step_weight
	var front := actor.world(Vector2(22 + step, -maxf(step * 0.35, 0.0)))
	var back := actor.world(Vector2(-23 - step, minf(step * 0.35, 0.0)))
	stage.draw_line(actor.world(Vector2(-34, 3)), actor.world(Vector2(34, 3)),
		Color("#0b121a"), 9.0, true)
	limb(hip, actor.world(Vector2(-17 - step * 0.5, -29 + fall * 0.25)), back,
		actor.ink.darkened(0.37), 6.0)
	limb(hip, actor.world(Vector2(14 + step * 0.5, -27 + fall * 0.28)), front, actor.ink, 6.0)
	stage.draw_line(hip, shoulder, actor.ink, 8.0, true)
	stage.draw_line(shoulder, head + Vector2(0, 11), actor.ink, 5.0, true)
	stage.draw_circle(head, 13.0, actor.ink, false, 4.0, true)
	var knot := head + Vector2(-actor.facing * 12, -4)
	var stream := clampf(actor.velocity * actor.facing / 500.0, 0.0, 1.0)
	var tail := Vector2(-actor.facing * (26 + stream * 23), 9 - stream * 15)
	var cloth := Color("#ff7357") if actor.boss else Color("#45c9c5")
	if actor.iaido:
		cloth = POSTURE
	stage.draw_colored_polygon(PackedVector2Array([knot, knot + tail, knot + tail * 0.57
		+ Vector2(0, 1), knot + tail * 0.78 + Vector2(0, 7), knot + Vector2(0, 5)]), cloth)
	stage.draw_line(knot, head + Vector2(actor.facing * 13, -5), cloth, 4.0, true)
	if actor.iaido:
		draw_iaido_outfit(actor, head, hip, shoulder)
	var elbow := shoulder.lerp(hand, 0.52) + Vector2(-actor.facing * 11, 13)
	if actor.state == Fighter.State.SWING and actor.cut == Fighter.Cut.HEAVY:
		limb(shoulder, elbow + Vector2(actor.facing * 22, 6), hand, actor.ink.darkened(0.32), 5.0)
		if actor.age < actor.windup:
			var glow := smoothstep(0.22, actor.windup, actor.age)
			stage.draw_circle(actor.blade()[1], 3 + 7 * glow, Color(HEAVY_LIGHT, glow * 0.55), true, -1, true)
	limb(shoulder, elbow, hand, actor.ink, 5.0)
	var edge := actor.blade()
	var blade_direction := Vector2.from_angle(actor.blade_angle()) * Vector2(actor.facing, 1)
	var normal := blade_direction.orthogonal()
	stage.draw_line(hand - blade_direction * 10, hand + blade_direction * 9,
		Color("#718189"), 6.0, true)
	stage.draw_line(hand + blade_direction * 9 - normal * 8,
		hand + blade_direction * 9 + normal * 8, POSTURE, 3.0, true)
	var blade_base := hand + blade_direction * 9
	var length := (edge[1] - edge[0]).length()
	if length > 0.1:
		var tip := blade_base + blade_direction * length
		stage.draw_colored_polygon(PackedVector2Array([blade_base - normal * 2,
			blade_base + normal * 3, tip - blade_direction * minf(10, length * 0.4) + normal * 1.5, tip]),
			PAPER if actor.parry_left <= 0.0 else POSTURE)
	stage.draw_circle(hand, 4.5, actor.ink, true, -1, true)
	if debug:
		var body := actor.body()
		stage.draw_line(body[0], body[1], Color(0.9, 0.3, 0.3, 0.26),
			Combat.BODY_RADIUS * 2.0, true)
		stage.draw_circle(body[0], Combat.BODY_RADIUS, Color("#f08383"), false, 1.0, true)
		stage.draw_circle(body[1], Combat.BODY_RADIUS, Color("#f08383"), false, 1.0, true)
		stage.draw_line(edge[0], edge[1], Color("#7cfa77") if actor.active()
			or actor.state == Fighter.State.GUARD else MUTED, 2.0, true)


func limb(a: Vector2, b: Vector2, c: Vector2, tint: Color, width: float) -> void:
	stage.draw_polyline(PackedVector2Array([a, b, c]), tint, width, true)
	stage.draw_circle(b, width * 0.5, tint, true, -1, true)


func draw_impact(elapsed: float) -> void:
	var tint := POSTURE if impact_kind >= Combat.Kind.PARRY else PAPER
	if impact_kind == Combat.Kind.HIT:
		tint = Color("#fa8f80")
	var fade := maxf(1.0 - elapsed / 0.32, 0.0)
	if (heavy_impact or dash_impact) and elapsed < 0.21:
		var accent := HEAVY_LIGHT if heavy_impact else DASH_LIGHT
		var axis := Vector2(0.29, 1).normalized() if heavy_impact else Vector2(1, -0.08)
		var power := 1.0 - elapsed / 0.21
		for side in [-1, 1]:
			var end: Vector2 = impact_at + axis * side * (70 + 230 * elapsed)
			var offset := axis.orthogonal() * 6 * power
			stage.draw_colored_polygon(PackedVector2Array([impact_at - offset, end, impact_at + offset]),
				Color(accent, power * 0.72))
			stage.draw_line(impact_at, end, Color(PAPER, power), 1.6, true)
	var count := 14 if impact_kind >= Combat.Kind.PARRY else 7
	if heavy_impact:
		count *= 2
	for i in range(count):
		var ray := Vector2.from_angle(i * TAU / count + 0.19)
		var travel := (73.0 + (i % 4) * 34.0) * elapsed
		stage.draw_line(impact_at + ray * travel,
			impact_at + ray * (travel + (9.0 + (i % 3) * 7.0) * fade),
			Color(tint, fade), 1.0 + fade, true)
	if impact_kind >= Combat.Kind.PARRY and elapsed < 0.23:
		stage.draw_arc(impact_at, 8.0 + elapsed * 165.0, 0, TAU, 36,
			Color(tint, fade * 0.55), 1.5, true)
	if elapsed < 0.13:
		stage.draw_circle(impact_at, 4.5, Color(tint, fade), true, -1, true)
	var label_height := 75.0 if heavy_impact else 32.0
	caption(MESSAGES[impact_kind], Vector2(impact_at.x - 78, impact_at.y - label_height - elapsed * 24),
		18, Color(tint, minf(impact_time * 4, 1.0)), 156)


func caption(value: String, at: Vector2, size: int, color: Color, centered := -1) -> void:
	var alignment := HORIZONTAL_ALIGNMENT_CENTER if centered > 0 else HORIZONTAL_ALIGNMENT_LEFT
	stage.draw_string(ui_font, at, value, alignment, centered, size, color)


func draw_hud() -> void:
	caption("1   连斩     /     2   居合", Vector2(360, 55), 16, MUTED, 280)
	draw_bars(player, 49, "你")
	draw_bars(rival, 711, "霜隙 · 居合" if second_boss else "首领 · 连斩")
	var prompt := "看准落刀按 K · 连招每刀都要接"
	if not started:
		prompt = "按移动、攻击或防御键开始"
		if second_boss:
			prompt = "移动或出招开始   ·   见鞘口闪光按 K，三次弹反破势"
	elif rival.health <= 0.0:
		prompt = "对练胜利   /   按 R 再战"
	elif player.health <= 0.0:
		prompt = "对练结束   /   按 R 再战"
	elif rival.state == Fighter.State.STAGGER:
		prompt = "架势崩溃 · 趁现在反击"
	elif phase == Phase.OPENING or (phase == Phase.ATTACK and rival.spent and rival.followups.is_empty()):
		prompt = "收招 · 按 J 反击"
	elif phase == Phase.RETREAT:
		prompt = "首领后撤"
	elif second_boss:
		prompt = ["一闪   ·   单拔", "双闪   ·   快  快", "骤雪   ·   快  快    缓    快  快"][routine]
	else:
		var sequence: Array = ROUTINES[routine]
		var index := sequence.size() - rival.followups.size() - 1 if phase == Phase.ATTACK else 0
		var names := {Cut.DASH: "冲", Cut.OPEN: "下劈", Cut.RISING: "回斩", Cut.HEAVY: "重"}
		prompt = "第 %d 式   ·   " % (routine + 1)
		for i in range(sequence.size()):
			var name_text: String = names[sequence[i]]
			prompt += ("【%s】" % name_text if i == index else name_text) + "   "
	caption(prompt, Vector2(130, 468), 21, PAPER, 740)
	caption("A / D  移动     J  挥刀     K  按住格挡 · 临撞按下弹反     R  重置     F1  调试",
		Vector2(40, 512), 16, MUTED, 920)
	if debug:
		var states := ["待机", "防御", "挥刀", "回弹", "硬直", "倒地"]
		caption("%s  |  弹反 %d ms  |  对手 %s" % [states[player.state],
			roundi(player.parry_left * 1000), states[rival.state]],
			Vector2(100, 543), 13, POSTURE, 800)


func draw_bars(actor: Fighter, x: float, label: String) -> void:
	caption(label, Vector2(x, 45), 17, actor.ink)
	caption("%03d" % roundi(actor.health), Vector2(x + 195, 45), 14, PAPER, 45)
	stage.draw_rect(Rect2(x, 57, 240, 7), Color("#2c3d48"))
	stage.draw_rect(Rect2(x, 57, 240 * actor.health / actor.max_health, 7), actor.ink)
	stage.draw_rect(Rect2(x, 71, 240, 4), Color("#2c3d48"))
	stage.draw_rect(Rect2(x, 71, 240 * actor.posture / actor.max_posture, 4), POSTURE)
