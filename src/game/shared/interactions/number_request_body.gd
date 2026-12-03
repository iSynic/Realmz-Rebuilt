## Carries a bounded integer-input prompt across the interaction boundary.

class_name NumberRequestBody
extends InteractionRequestBody

var prompt: String
var minimum: int
var maximum: int


func to_data() -> Dictionary:
	return {"prompt": prompt, "min": minimum, "max": maximum}


func prompt_text() -> String:
	return prompt
