extends RefCounted

const Fighter = preload("res://fighter.gd")
const BODY_RADIUS := 13.0
const EDGE_RADIUS := 3.8
const SAMPLES := 5
const HIT_ADVANTAGE := 0.08

enum Kind { HIT, BLOCK, PARRY, BREAK }


static func contact(attacker: Fighter, defender: Fighter, old_edge: PackedVector2Array,
		old_guard: PackedVector2Array, old_body: PackedVector2Array) -> Dictionary:
	if not attacker.active() or defender.state == Fighter.State.DOWN:
		return {}
	var edge := attacker.blade()
	var guard := defender.blade()
	var body := defender.body()
	var frontal := (attacker.x - defender.x) * defender.facing > 0.0
	for sample in range(SAMPLES + 1):
		var t := float(sample) / SAMPLES
		var heel := old_edge[0].lerp(edge[0], t)
		var tip := old_edge[1].lerp(edge[1], t)
		if frontal and defender.state == Fighter.State.GUARD:
			var clash := Geometry2D.get_closest_points_between_segments(
				heel, tip, old_guard[0].lerp(guard[0], t), old_guard[1].lerp(guard[1], t))
			if clash[0].distance_squared_to(clash[1]) <= EDGE_RADIUS * EDGE_RADIUS:
				var kind := Kind.PARRY if defender.parry_left > 0.0 else Kind.BLOCK
				return {"kind": kind, "at": clash[0].lerp(clash[1], 0.5), "t": t}
		var flesh := Geometry2D.get_closest_points_between_segments(
			heel, tip, old_body[0].lerp(body[0], t), old_body[1].lerp(body[1], t))
		if flesh[0].distance_squared_to(flesh[1]) <= BODY_RADIUS * BODY_RADIUS:
			return {"kind": Kind.HIT, "at": flesh[0], "t": t}
	return {}


static func resolve(attacker: Fighter, defender: Fighter, kind: Kind) -> Kind:
	attacker.spent = true
	var heavy := attacker.cut == Fighter.Cut.HEAVY
	var chaining := not attacker.followups.is_empty()
	match kind:
		Kind.PARRY:
			defender.enter(Fighter.State.GUARD)
			defender.parry_left = 0.0
			defender.guard_rebound = 0.14
			defender.velocity = -defender.facing * 58.0
			defender.parry_lock = 0.0
			var strain := 35.0 if heavy else 25.0
			var pressure := 12.0 if chaining else strain
			if attacker.pressure(27.0 if attacker.iaido else pressure):
				attacker.break_stance()
				return Kind.BREAK
			if chaining:
				attacker.velocity = -attacker.facing * 48.0
				attacker.link_cut()
				return kind
			attacker.enter(Fighter.State.RECOIL, 0.82 if heavy else 0.54)
			attacker.velocity = -attacker.facing * 87.0
		Kind.BLOCK:
			if not chaining:
				attacker.enter(Fighter.State.RECOIL, 0.30)
			attacker.velocity = -attacker.facing * 35.0
			var block_cost := 19.0 if heavy else 12.0
			if defender.pressure(17.0 if attacker.iaido else block_cost):
				attacker.followups.clear()
				defender.break_stance()
				return Kind.BREAK
			if chaining:
				attacker.link_cut()
			defender.enter(Fighter.State.RECOIL, 0.14)
			defender.velocity = -defender.facing * 105.0
		Kind.HIT:
			var exposed := defender.state == Fighter.State.STAGGER
			var damage := 15.0 if defender.boss else 20.0
			if attacker.iaido:
				damage = 14.0
			if heavy:
				damage = 30.0
			defender.health = maxf(0.0, defender.health - (34.0 if exposed else damage))
			defender.velocity = -defender.facing * 145.0
			if defender.health <= 0.0:
				defender.enter(Fighter.State.DOWN)
			elif defender.pressure(6.0 if defender.iaido else 15.0):
				attacker.followups.clear()
				defender.break_stance()
				return Kind.BREAK
			elif defender.boss and defender.state == Fighter.State.SWING and not defender.spent:
				# A committed sequence can be broken by posture damage.
				defender.velocity = 0.0
			elif exposed:
				var remaining := defender.duration - defender.age
				defender.enter(Fighter.State.STAGGER, maxf(0.27, remaining))
			elif chaining:
				defender.enter(Fighter.State.RECOIL, 0.12)
			else:
				var recovery_left := maxf(attacker.duration - attacker.age, 0.0)
				defender.enter(Fighter.State.RECOIL, recovery_left + HIT_ADVANTAGE)
	return kind
