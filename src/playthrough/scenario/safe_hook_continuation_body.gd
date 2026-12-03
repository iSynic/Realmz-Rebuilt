## Carries one interactive Phase 3 spell-cast or item-use hook across VM yields and saves.

class_name SafeHookContinuationBody
extends SessionContinuationBody

var hook_kind: StringName = &""
var action_id: String = ""
var actor_id: String = ""
var spell_id: String = ""
var instance_id: String = ""
var item_id: String = ""
var power: int = 0
var in_combat: bool = false
var target_ids: Array[String] = []
var has_target_coordinate: bool = false
var target_coordinate: Vector2i = CombatFlow.INVALID_COORDINATE
var rotation: int = 0
var target_coordinates: Array[Vector2i] = []
var spell_points_spent: int = 0
var source_battle_id: String = ""


func wire_payload(kind: StringName) -> Dictionary:
	var coords: Array[Array] = []
	for coord: Vector2i in target_coordinates:
		coords.append([coord.x, coord.y])
	return {
		"kind": String(kind),
		"hookKind": String(hook_kind),
		"actionId": action_id,
		"actorId": actor_id,
		"spellId": spell_id,
		"instanceId": instance_id,
		"itemId": item_id,
		"power": power,
		"inCombat": in_combat,
		"targetIds": target_ids.duplicate(),
		"hasTargetCoordinate": has_target_coordinate,
		"targetX": target_coordinate.x if has_target_coordinate else 0,
		"targetY": target_coordinate.y if has_target_coordinate else 0,
		"rotation": rotation,
		"targetCoordinates": coords,
		"spellPointsSpent": spell_points_spent,
		"sourceBattleId": source_battle_id,
	}
