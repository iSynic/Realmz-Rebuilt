## Chooses the battlefield cell a spell or item Safe hook receives as `targetCoord`.

class_name CombatHookTargetCoordinate
extends RefCounted

const SEARCH_RADIUS := 3


## The player's chosen cell wins. An untargeted use gets the open cell nearest the actor, so a hook
## can place something on the battlefield without the scenario needing a targeting step.
static func resolve(state: GameState, content: RealmzContent, rules: RealmzRules, actor_id: String, chosen: Vector2i) -> Vector2i:
	if chosen != CombatFlow.INVALID_COORDINATE:
		return chosen
	if state == null or content == null or rules == null or state.combat == null or state.combat.completed or state.combat.battlefield == null:
		return CombatFlow.INVALID_COORDINATE
	var battlefield := state.combat.battlefield
	var map := content.world.map_by_id(battlefield.map_id)
	var terrain_set := content.world.battle_terrain_set_for_map(map, state.world) if map != null else null
	if terrain_set == null or not battlefield.actors.has_actor(actor_id):
		return CombatFlow.INVALID_COORDINATE
	var origin: Vector2i = battlefield.actors.actor_footprint(actor_id)[0]
	for radius: int in range(1, SEARCH_RADIUS + 1):
		for dy: int in range(-radius, radius + 1):
			for dx: int in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dy)) != radius:
					continue
				var cell := origin + Vector2i(dx, dy)
				if rules.battlefield.monster_footprint_is_open(battlefield, terrain_set, cell, 0):
					return cell
	return CombatFlow.INVALID_COORDINATE
