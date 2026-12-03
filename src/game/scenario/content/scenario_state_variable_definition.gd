## Defines one immutable declared scenario persistent state variable.

class_name ScenarioStateVariableDefinition
extends RefCounted

var scope: String
var name: String
var value_type: StringName
var default_value: Variant
var description: String


func _init(state_scope: String, variable_name: String, declared_type: StringName, initial_value: Variant, variable_description: String = "") -> void:
	scope = state_scope
	name = variable_name
	value_type = declared_type
	default_value = initial_value
	description = variable_description


func duplicate_default() -> Variant:
	if default_value is Array:
		var array_value: Array = default_value
		return array_value.duplicate(true)
	if default_value is Dictionary:
		var dict_value: Dictionary = default_value
		return dict_value.duplicate(true)
	return default_value


static func resolve_owner(scenario: ScenarioDefinition, state_scope: String, explicit_owner_id: String, variable_name: String, fallback_owner_id: String, current_map_id: String = "") -> String:
	if not explicit_owner_id.is_empty():
		return explicit_owner_id
	if scenario != null and scenario.state_definition(state_scope, variable_name) != null:
		if state_scope == "action":
			return fallback_owner_id
		if state_scope == "map":
			return current_map_id if not current_map_id.is_empty() else "global"
		return "global"
	return fallback_owner_id
