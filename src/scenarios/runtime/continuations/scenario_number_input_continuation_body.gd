## Carries Safe number-input bounds across save and restore boundaries.

class_name ScenarioNumberInputContinuationBody
extends ScenarioRuntimeContinuationBody

var minimum: int = 0
var maximum: int = 0


func wire_payload() -> Dictionary:
	return {"min": minimum, "max": maximum}
