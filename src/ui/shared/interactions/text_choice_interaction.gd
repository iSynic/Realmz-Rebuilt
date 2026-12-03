## Presents the dynamic text choice interaction without owning gameplay state.

class_name TextChoiceInteraction
extends InteractionComponent

var _autojournal_enabled: bool = false
var _manual_journal_available: bool = false
var _acknowledgement_body: InteractionResponse.AcknowledgeBody
var _backout_body: InteractionResponse.ChoiceBody


func configure(autojournal_enabled: bool) -> void:
	_autojournal_enabled = autojournal_enabled


func build(request: InteractionRequest) -> void:
	_manual_journal_available = false
	_acknowledgement_body = null
	_backout_body = null
	(%ChoicePane as PanelContainer).visible = false
	(%NumberPane as PanelContainer).visible = false
	var existing_confirm := (%NumberRow as HBoxContainer).get_node_or_null("NumberConfirm")
	if existing_confirm != null:
		(%NumberRow as HBoxContainer).remove_child(existing_confirm)
		existing_confirm.free()
	match request.kind:
		&"encounter_choice", &"scenario_choice":
			var body := request.body as ChoiceRequestBody
			if body == null: return
			var grid := _choice_grid(1, true)
			for index: int in body.options.size():
				var option := body.options[index]
				var label := option.label if not option.label.is_empty() else "Option %d" % (index + 1)
				_add_choice(grid, "%d · %s" % [index + 1, label], InteractionResponse.ChoiceBody.new(index), "Choice%d" % (index + 1))
			if body.can_back_out:
				_backout_body = InteractionResponse.ChoiceBody.new(-1, true)
				_add_choice(grid, "Back out", _backout_body, "ChoiceBackOut")
		&"scenario_number":
			var body := request.body as NumberRequestBody
			if body == null: return
			_build_number_input(body)
		&"yes_no":
			var body := request.body as YesNoRequestBody
			if body == null: return
			var grid := _choice_grid(2, true)
			_add_choice(grid, body.yes_label, InteractionResponse.YesNoBody.new(true), "ChoiceYes")
			_add_choice(grid, body.no_label, InteractionResponse.YesNoBody.new(false), "ChoiceNo")
		&"acknowledge":
			var body := request.body as AcknowledgeRequestBody
			if body == null: return
			var take_note_on_continue := body.journal_eligible and not body.journal_recorded and _autojournal_enabled
			_acknowledgement_body = InteractionResponse.AcknowledgeBody.new(take_note_on_continue)
			if body.prompt.strip_edges().is_empty() or body.presentation == &"scenario-action-modal":
				var grid := _choice_grid(1, true)
				var continue_button := (load(RESPONSE_BUTTON_SCENE_PATH) as PackedScene).instantiate() as Button
				continue_button.name = "AcknowledgeContinue"
				continue_button.text = "Continue"
				UiSizing.minimum_size(continue_button, Vector2(140.0, 38.0))
				continue_button.theme_type_variation = &"ClassicChoiceButton"
				continue_button.pressed.connect(submit_acknowledgement)
				grid.add_child(continue_button)
			if body.journal_eligible and not body.journal_recorded and not take_note_on_continue:
				_manual_journal_available = true


func preferred_initial_focus() -> Control:
	var number_pane := %NumberPane as PanelContainer
	if number_pane != null and number_pane.visible:
		return %NumberSpin as SpinBox
	return null


func _build_number_input(body: NumberRequestBody) -> void:
	var pane := %NumberPane as PanelContainer
	pane.visible = true
	pane.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var spin := %NumberSpin as SpinBox
	spin.min_value = float(body.minimum)
	spin.max_value = float(body.maximum)
	spin.step = 1.0
	spin.rounded = true
	spin.value = float(body.minimum)
	UiSizing.minimum_size(spin, Vector2(120.0, 38.0))
	var confirm := (load(RESPONSE_BUTTON_SCENE_PATH) as PackedScene).instantiate() as Button
	confirm.name = "NumberConfirm"
	confirm.text = "Confirm"
	confirm.theme_type_variation = &"ClassicChoiceButton"
	UiSizing.minimum_size(confirm, Vector2(120.0, 38.0))
	confirm.pressed.connect(_submit_number)
	(%NumberRow as HBoxContainer).add_child(confirm)
	var line_edit := spin.get_line_edit()
	if line_edit != null and not line_edit.text_submitted.is_connected(_on_number_text_submitted):
		line_edit.text_submitted.connect(_on_number_text_submitted)


func _on_number_text_submitted(_text: String) -> void:
	_submit_number()


func _submit_number() -> void:
	var spin := %NumberSpin as SpinBox
	if spin == null or not (%NumberPane as PanelContainer).visible:
		return
	spin.apply()
	var submitted := clampi(roundi(spin.value), int(spin.min_value), int(spin.max_value))
	response_body_submitted.emit(InteractionResponse.NumberBody.new(submitted))


func submit_acknowledgement() -> bool:
	if _acknowledgement_body == null:
		return false
	var body := _acknowledgement_body
	_acknowledgement_body = null
	response_body_submitted.emit(body)
	return true


func handle_back() -> bool:
	if _backout_body == null:
		return false
	var body := _backout_body
	_backout_body = null
	response_body_submitted.emit(body)
	return true


func _unhandled_key_input(event: InputEvent) -> void:
	if not _manual_journal_available or not event is InputEventKey:
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo or key_event.keycode != KEY_N:
		return
	_manual_journal_available = false
	_acknowledgement_body = null
	response_body_submitted.emit(InteractionResponse.AcknowledgeBody.new(true))
	get_viewport().set_input_as_handled()


func _choice_grid(columns: int, content_width: bool = false) -> GridContainer:
	var pane := %ChoicePane as PanelContainer
	pane.visible = true
	pane.size_flags_horizontal = Control.SIZE_SHRINK_CENTER if content_width else Control.SIZE_EXPAND_FILL
	var grid := %ChoiceGrid as GridContainer
	grid.columns = columns
	return grid


func _add_choice(parent: Container, label: String, body: InteractionResponse.Body, node_name: String) -> void:
	var button := add_response_to(parent, label, body)
	button.name = node_name
	UiSizing.minimum_size(button, Vector2(140.0, 38.0))
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.theme_type_variation = &"ClassicChoiceButton"
