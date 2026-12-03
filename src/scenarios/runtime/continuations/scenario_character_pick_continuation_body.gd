## Carries Safe character-picker party snapshot IDs across save and restore boundaries.

class_name ScenarioCharacterPickContinuationBody
extends ScenarioRuntimeContinuationBody

var character_ids: Array[String] = []


func wire_payload() -> Dictionary:
	return {"characterIds": character_ids.duplicate()}
