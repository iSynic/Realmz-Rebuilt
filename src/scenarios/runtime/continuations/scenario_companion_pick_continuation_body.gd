## Carries Safe companion-picker choices across save and restore boundaries.

class_name ScenarioCompanionPickContinuationBody
extends ScenarioRuntimeContinuationBody

var companion_ids: Array[String] = []
var allow_cancel: bool = false


func wire_payload() -> Dictionary:
	var data := {"companionIds": companion_ids.duplicate()}
	if allow_cancel:
		data["allowCancel"] = true
	return data
