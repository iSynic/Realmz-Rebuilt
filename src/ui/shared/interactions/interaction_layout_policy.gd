## Presents interaction layout policy through the Godot interface.

class_name InteractionLayoutPolicy
extends RefCounted

const COMBAT_COMMAND_BASE_WIDTH := 1280.0
const COMBAT_COMMAND_BASE_HEIGHT := 100.0
const COMBAT_FIXED_HEIGHT := 90.0


static func split_character_selection(request: InteractionRequest, passive_text: bool, textbox: Rect2, profile: UiLayoutProfile) -> bool:
	var scale_value := profile.font_scale if profile != null else 1.0
	return uses_textbox_region(request, passive_text) and request != null and request.kind == InteractionRequest.CHARACTER_SELECTION and textbox.size.x >= 600.0 * scale_value


static func textbox_theme_variation(request: InteractionRequest = null) -> StringName:
	return &"ClassicOpenRight" if request != null and request.kind == InteractionRequest.COMBAT else &"ClassicTextboxOverlay"


static func preferred_modal_size(request: InteractionRequest, available_size: Vector2, interface_scale: float = 1.0) -> Vector2:
	var available := available_size / interface_scale
	var preferred := Vector2(700.0, 520.0)
	var minimum := Vector2(300.0, 260.0)
	if request != null:
		match request.kind:
			InteractionRequest.SESSION_LIFECYCLE:
				var lifecycle := request.body as LifecycleRequestBody
				preferred = Vector2(560.0, 220.0) if lifecycle != null and lifecycle.operation != &"quit-application" else Vector2(460.0, 135.0)
				minimum = Vector2(420.0, 190.0) if lifecycle != null and lifecycle.operation != &"quit-application" else Vector2(340.0, 135.0)
			InteractionRequest.WORD_AND_ACTION:
				preferred = Vector2(720.0, 260.0)
				minimum = Vector2(520.0, 180.0)
			InteractionRequest.THIEF_ENCOUNTER:
				preferred = Vector2(760.0, minf(410.0, available.y - 20.0))
				minimum = Vector2(560.0, 310.0)
			InteractionRequest.LEVEL_UP:
				var body := request.body as LevelUpRequestBody
				preferred = Vector2(1080.0, minf(760.0, available.y - 20.0)) if body != null and body.mode == &"spell-selection" else Vector2(640.0, 304.0)
				# The level result is a short card: who levelled, four gains, Continue.
				if body == null or body.mode != &"spell-selection": minimum = Vector2(460.0, 250.0)
			InteractionRequest.ALLY_SELECTION:
				preferred = Vector2(820.0, 500.0)
	var desired := preferred.min(available - Vector2(20.0, 20.0))
	return desired.max(minimum).min(available) * interface_scale


## The centred rectangle of a dialog that is neither a textbox prompt nor a full-stage
## workspace. `minimum` is the dialog's content plus its panel padding.
static func centred_modal_rect(request: InteractionRequest, application_rect: Rect2, stage_rect: Rect2, minimum: Vector2, interface_scale: float = 1.0) -> Rect2:
	var region := application_rect if uses_application_modal_region(request) else stage_rect
	var thief := request != null and request.kind == InteractionRequest.THIEF_ENCOUNTER
	if thief and (minimum.x > region.size.x or minimum.y > region.size.y):
		region = application_rect
	var desired := preferred_modal_size(request, region.size, interface_scale)
	if thief:
		desired.y = minf(maxf(280.0 * interface_scale, minimum.y), region.size.y - 4.0)
	# A lifecycle or pick-lock dialog is as tall as its content, with no empty band below.
	if request != null and request.kind in [InteractionRequest.SESSION_LIFECYCLE, InteractionRequest.PICK_LOCK]:
		desired.y = minf(minimum.y + 16.0 * interface_scale, region.size.y - 4.0)
	return Rect2(region.position + (region.size - desired) * 0.5, desired)


static func floating_choice_rect(stage_rect: Rect2, textbox_rect: Rect2, minimum: Vector2, interface_scale: float = 1.0) -> Rect2:
	var available_width := minf(maxf(300.0 * interface_scale, stage_rect.size.x - 20.0 * interface_scale), maxf(300.0 * interface_scale, textbox_rect.size.x))
	var modal_size := Vector2(
		minf(maxf(520.0 * interface_scale, minimum.x), available_width),
		minf(maxf(116.0 * interface_scale, minimum.y), maxf(116.0 * interface_scale, stage_rect.size.y - 20.0 * interface_scale))
	)
	var centered_x := textbox_rect.position.x + (textbox_rect.size.x - modal_size.x) * 0.5
	var attached_y := textbox_rect.position.y - modal_size.y - 4.0 * interface_scale
	return Rect2(Vector2(clampf(centered_x, maxf(0.0, stage_rect.position.x - 10.0 * interface_scale), stage_rect.end.x - modal_size.x - 10.0 * interface_scale), maxf(stage_rect.position.y + 10.0 * interface_scale, attached_y)), modal_size)


static func uses_textbox_region(request: InteractionRequest, passive_text: bool = false) -> bool:
	return passive_text or request != null and not uses_classic_click_modal(request) and not is_player_map_request(request) and not is_scrolling_text_request(request) and request.kind in [&"acknowledge", &"yes_no", &"encounter_choice", &"scenario_choice", &"scenario_number", &"character_selection", &"complex_encounter", &"combat_action"]


static func uses_classic_click_modal(request: InteractionRequest) -> bool:
	if request == null or request.kind != InteractionRequest.ACKNOWLEDGE:
		return false
	var body := request.body as AcknowledgeRequestBody
	return body != null and body.presentation == &"classic-click-modal"


static func classic_click_modal_rect(application_rect: Rect2, textbox_rect: Rect2, interface_scale: float = 1.0, minimum: Vector2 = Vector2.ZERO) -> Rect2:
	var desired := Vector2(174.0, 60.0).max(minimum / interface_scale) * interface_scale
	desired = desired.min(application_rect.size - Vector2(40.0, 40.0) * interface_scale)
	var preferred_y := textbox_rect.position.y - desired.y - 12.0 * interface_scale
	return Rect2(
		Vector2(
			application_rect.position.x + (application_rect.size.x - desired.x) * 0.5,
			clampf(preferred_y, application_rect.position.y + 20.0 * interface_scale, application_rect.end.y - desired.y - 20.0 * interface_scale)
		),
		desired
	)


static func classic_flash_modal_rect(application_rect: Rect2, textbox_rect: Rect2, interface_scale: float = 1.0, minimum: Vector2 = Vector2.ZERO) -> Rect2:
	var desired := Vector2(520.0, 118.0).max(minimum / interface_scale) * interface_scale
	desired = desired.min(application_rect.size - Vector2(40.0, 40.0) * interface_scale)
	var preferred_y := textbox_rect.position.y - desired.y - 12.0 * interface_scale
	return Rect2(
		Vector2(
			application_rect.position.x + (application_rect.size.x - desired.x) * 0.5,
			clampf(preferred_y, application_rect.position.y + 20.0 * interface_scale, application_rect.end.y - desired.y - 20.0 * interface_scale)
		),
		desired
	)


static func interaction_vertical_scroll_mode(request: InteractionRequest) -> int:
	return ScrollContainer.SCROLL_MODE_DISABLED if request != null and (uses_application_workspace(request) or uses_application_modal_region(request) or is_scrolling_text_request(request) or request.kind == InteractionRequest.COMBAT) else ScrollContainer.SCROLL_MODE_AUTO


static func combat_command_scale(combat_rect: Rect2) -> float:
	if not combat_rect.has_area():
		return 1.0
	var width_scale := combat_rect.size.x / COMBAT_COMMAND_BASE_WIDTH
	var available_command_height := maxf(0.0, combat_rect.size.y - COMBAT_FIXED_HEIGHT)
	var height_scale := available_command_height / COMBAT_COMMAND_BASE_HEIGHT
	return clampf(minf(width_scale, height_scale), 1.0, 2.0)


static func uses_floating_choice_modal(request: InteractionRequest) -> bool:
	return request != null and request.kind in [InteractionRequest.YES_NO, InteractionRequest.ENCOUNTER_CHOICE, InteractionRequest.INDEXED_CHOICE, InteractionRequest.NUMBER_INPUT]


static func uses_full_stage_region(request: InteractionRequest) -> bool:
	return uses_application_workspace(request) or is_scrolling_text_request(request)


static func uses_application_workspace(request: InteractionRequest) -> bool:
	return request != null and request.kind in [InteractionRequest.TREASURE_DISTRIBUTION, InteractionRequest.SHOP, InteractionRequest.TEMPLE, InteractionRequest.BANK, InteractionRequest.POOLED_WEALTH_DEPARTURE]


static func uses_application_modal_region(request: InteractionRequest) -> bool:
	return request != null and request.kind in [InteractionRequest.AGE_UPDATE, InteractionRequest.PICK_LOCK, InteractionRequest.SESSION_LIFECYCLE, InteractionRequest.ALLY_SELECTION, InteractionRequest.LEVEL_UP]


static func interaction_region(request: InteractionRequest, textbox_rect: Rect2, combat_rect: Rect2 = Rect2()) -> Rect2:
	if request == null or request.kind != &"combat_action":
		return textbox_rect
	return combat_rect if combat_rect.has_area() else textbox_rect


static func is_player_map_request(request: InteractionRequest) -> bool:
	if request == null or request.kind != InteractionRequest.ACKNOWLEDGE:
		return false
	var body := request.body as AcknowledgeRequestBody
	return body != null and body.presentation == &"player-map"


static func is_scrolling_text_request(request: InteractionRequest) -> bool:
	if request == null or request.kind != InteractionRequest.ACKNOWLEDGE:
		return false
	var body := request.body as AcknowledgeRequestBody
	return body != null and body.presentation == &"classic-scrolling-text"
