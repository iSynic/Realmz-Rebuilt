## Stores one live status-effect or shapeshift-form instance on a character or monster.

class_name ActiveStatusEffect
extends RefCounted

const MAX_ACTIVE_EFFECTS := 64
const MAX_PAYLOAD_KEYS := 32
const MAX_PAYLOAD_DEPTH := 2
const MAX_PAYLOAD_BYTES := 1024
const VALID_UNITS: Array[String] = ["rounds", "minutes", "permanent"]
const WIRE_FIELDS: Array[String] = [
	"instanceId", "definitionId", "sourceActorId", "appliedOrder",
	"stacks", "intensity", "remainingDuration", "durationUnit", "payload",
]

var instance_id: String = ""
var definition_id: String = ""
var source_actor_id: String = ""
var applied_order: int = 0
var stacks: int = 1
var intensity: int = 1
var remaining_duration: int = 0
var duration_unit: StringName = &"rounds"
var payload: Dictionary = {}
var definition: StatusEffectDefinition = null


func _init(effect_instance_id: String = "", effect_definition_id: String = "", applied_sequence: int = 0, remaining: int = 0, unit: StringName = &"rounds", bound_definition: StatusEffectDefinition = null) -> void:
	instance_id = effect_instance_id
	definition_id = effect_definition_id
	applied_order = applied_sequence
	remaining_duration = remaining
	duration_unit = unit
	definition = bound_definition


func copy() -> ActiveStatusEffect:
	var cloned := ActiveStatusEffect.new(instance_id, definition_id, applied_order, remaining_duration, duration_unit, definition)
	cloned.source_actor_id = source_actor_id
	cloned.stacks = stacks
	cloned.intensity = intensity
	cloned.payload = payload.duplicate(true)
	return cloned


func to_data() -> Dictionary:
	return {
		"instanceId": instance_id,
		"definitionId": definition_id,
		"sourceActorId": source_actor_id,
		"appliedOrder": applied_order,
		"stacks": stacks,
		"intensity": intensity,
		"remainingDuration": remaining_duration,
		"durationUnit": String(duration_unit),
		"payload": payload.duplicate(true),
	}


static func from_data(value: Variant) -> ActiveStatusEffect:
	if not value is Dictionary:
		return null
	var data: Dictionary = value
	if data.size() != WIRE_FIELDS.size():
		return null
	for field: String in WIRE_FIELDS:
		if not data.has(field):
			return null
	if not data["instanceId"] is String or not data["definitionId"] is String or not data["sourceActorId"] is String or not data["durationUnit"] is String or not data["payload"] is Dictionary:
		return null
	var effect_id: String = data["instanceId"]
	var def_id: String = data["definitionId"]
	var source_id: String = data["sourceActorId"]
	var unit_text: String = data["durationUnit"]
	var raw_payload: Dictionary = data["payload"]
	if effect_id.is_empty() or def_id.is_empty() or not VALID_UNITS.has(unit_text) or not payload_is_valid(raw_payload):
		return null
	var order := _integer(data["appliedOrder"])
	var stack_count := _integer(data["stacks"])
	var power_intensity := _integer(data["intensity"])
	var remaining := _integer(data["remainingDuration"])
	if order < 0 or stack_count < 1 or stack_count > 64 or power_intensity < -32768 or power_intensity > 32767 or remaining < 0 or remaining > 32767:
		return null
	var effect := ActiveStatusEffect.new(effect_id, def_id, order, remaining, StringName(unit_text))
	effect.source_actor_id = source_id
	effect.stacks = stack_count
	effect.intensity = power_intensity
	effect.payload = _normalize_payload(raw_payload)
	return effect


static func encode_list(effects: Array[ActiveStatusEffect]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for effect: ActiveStatusEffect in effects:
		if effect != null:
			result.append(effect.to_data())
	return result


static func decode_list(value: Variant) -> Variant:
	if not value is Array:
		return null
	var entries: Array = value
	if entries.size() > MAX_ACTIVE_EFFECTS:
		return null
	var result: Array[ActiveStatusEffect] = []
	var seen_ids: Dictionary = {}
	for entry: Variant in entries:
		var decoded := from_data(entry)
		if decoded == null or seen_ids.has(decoded.instance_id):
			return null
		seen_ids[decoded.instance_id] = true
		result.append(decoded)
	return result


static func payload_is_valid(data: Dictionary) -> bool:
	if data.size() > MAX_PAYLOAD_KEYS or not _payload_value_valid(data, 0):
		return false
	return JSON.stringify(data, "", true).to_utf8_buffer().size() <= MAX_PAYLOAD_BYTES


static func _payload_value_valid(value: Variant, depth: int) -> bool:
	if value == null or value is bool or value is int or value is String:
		return true
	if value is float:
		var number: float = value
		return is_finite(number)
	if depth >= MAX_PAYLOAD_DEPTH:
		return false
	if value is Array:
		var items: Array = value
		if items.size() > MAX_PAYLOAD_KEYS:
			return false
		for entry: Variant in items:
			if not _payload_value_valid(entry, depth + 1):
				return false
		return true
	if value is Dictionary:
		var map: Dictionary = value
		if map.size() > MAX_PAYLOAD_KEYS:
			return false
		for key: Variant in map.keys():
			if not key is String or not _payload_value_valid(map[key], depth + 1):
				return false
		return true
	return false


static func _normalize_payload(data: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for key: Variant in data.keys():
		if key is String:
			var key_text: String = key
			result[key_text] = _normalize_value(data[key_text])
	return result


static func _normalize_value(value: Variant) -> Variant:
	if value is float:
		var number: float = value
		if is_finite(number) and number == floor(number) and absf(number) <= 9_007_199_254_740_991.0:
			return int(number)
		return number
	if value is Array:
		var items: Array = value
		var out: Array = []
		for entry: Variant in items:
			out.append(_normalize_value(entry))
		return out
	if value is Dictionary:
		var map: Dictionary = value
		return _normalize_payload(map)
	return value


static func _integer(value: Variant) -> int:
	if value is int:
		var integer_val: int = value
		return integer_val
	if value is float:
		var number: float = value
		if is_finite(number) and number == floor(number) and absf(number) <= 9_007_199_254_740_991.0:
			return int(number)
	return -100_000
