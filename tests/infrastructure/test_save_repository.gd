extends RealmzTestCase

const FIXTURE_PATH: String = "res://tests/fixtures/packages/realmz2-synthetic-fixture.realmz2"
const TEST_ROOT: String = "user://realmz2-tests/save-preview-index"
const SaveSlotPreviewScript := preload("res://src/playthrough/session/save_slot_preview.gd")


func run() -> void:
	var loaded := load_test_package(FIXTURE_PATH)
	if not loaded.is_ok():
		return
	var campaign_id: String = loaded.content.campaign_id
	var campaign_path := TEST_ROOT.path_join(campaign_id)
	_reset_files(campaign_path, ["quick.r2save", "quick.r2save.bak", "mismatch.r2save", "legacy.r2save", "broken.r2save", "named-slot.r2save", "updated.r2save", "updated.r2save.tmp", "updated.r2save.bak", "active-slot", "active-slot.bak", "rotation.r2save", "rotation.r2save.bak", "rotation.r2save.bak.rotation"])
	var session := GameSession.new(); assert_equal(session.start(loaded.content, 7).state, SessionStep.State.COMPLETED, "save-preview session starts")
	var first := session.snapshot()
	if first == null:
		return
	assert_true(first.game_state.scenario_progress.set_quest_value(127, -1), "the last native quest slot survives the existing full-state v9 write/readback checks")
	var valid_root: Dictionary = save_data(first); var legacy_vm_data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/oracle/legacy-vm-snapshots.json"))
	var v5 := valid_root.duplicate(true); v5.formatVersion = 5; v5.gameState.clock = {"totalMinutes": 61}; v5.scenarioVm = legacy_vm_data.vm2.duplicate(true)
	v5.gameState.erase("classicEncounterMemory")
	var v5_before := CanonicalJson.encode(v5); var decoded_v5 := SaveEnvelope.from_data(JSON.parse_string(JSON.stringify(v5))); var restored_v5 := GameSession.new(); var restore_v5 := restored_v5.restore(loaded.content, decoded_v5)
	assert_true(decoded_v5 != null and decoded_v5.to_data().formatVersion == 5 and restore_v5.state == SessionStep.State.COMPLETED and save_data(restored_v5.snapshot()).formatVersion == SaveEnvelope.FORMAT_VERSION and decoded_v5.game_state.clock.to_data() == {"day": 1, "hour": 1, "minute": 1} and CanonicalJson.encode(v5) == v5_before and CanonicalJson.encode(decoded_v5.rng_state.to_data()) == CanonicalJson.encode(v5.rng), "v5 reading preserves its original wire/time/RNG; detached session restore makes the next save v9 without replay")
	var v6 := valid_root.duplicate(true); v6.formatVersion = 6; v6.scenarioVm = legacy_vm_data.vm3.duplicate(true); v6.classicExecution = first.classic_execution.to_data()
	v6.gameState.erase("classicEncounterMemory")
	var decoded_v6 := SaveEnvelope.from_data(v6); var schema_four_v6 := v6.duplicate(true); schema_four_v6.scenarioVm = legacy_vm_data.vm4.duplicate(true)
	assert_equal([decoded_v6 != null and decoded_v6.scenario_vm.native_invocation_begun, decoded_v6.scenario_vm.legacy_step_count if decoded_v6 != null else null, CanonicalJson.encode(decoded_v6.to_data()) == CanonicalJson.encode(v6) if decoded_v6 != null else false, SaveEnvelope.from_data(schema_four_v6)], [true, 47, true, null], "save v6 with VM schema 3 preserves its canonical wire and typed historical counter; v6 claiming VM schema 4 rejects")
	var legacy_v7_v8: Dictionary = valid_root.duplicate(true); legacy_v7_v8.scenarioVm = legacy_vm_data.vm4.duplicate(true); legacy_v7_v8.classicExecution = first.classic_execution.to_data(); legacy_v7_v8.formatVersion = 7
	legacy_v7_v8.gameState.erase("classicEncounterMemory")
	var decoded_v7 := SaveEnvelope.from_data(legacy_v7_v8); legacy_v7_v8.formatVersion = 8; var decoded_v8 := SaveEnvelope.from_data(legacy_v7_v8)
	assert_true(decoded_v7 != null and decoded_v8 != null, "legacy save v7 and v8 decode their native VM schema 4 records")
	var legacy_choices := valid_root.duplicate(true)
	legacy_choices.gameState.eliminatedSimpleOptions = ["32:0"]
	legacy_choices.gameState.worldOverlays.randomRegions = [RandomRegionState.new("land:0:randlevel:rect:3", 100, 1, 2, [0, 0, 0]).to_data()]
	var legacy_envelope := SaveEnvelope.from_data(legacy_choices)
	var translator := CompleteRecordStateUpdate.new()
	var record_pair := {"simpleSlots": {"32": [1, 2]}, "shopIndexes": {}, "timerPositions": [0], "randomRegionIds": {"land:0:randlevel:rect:3": "land:0:rect:3"}}
	var translated := translator.translate(legacy_envelope, record_pair, "a".repeat(64))
	var expected_translation := legacy_choices.duplicate(true)
	expected_translation.packageHash = "a".repeat(64)
	expected_translation.gameState.eliminatedSimpleOptions = ["32:1"]
	expected_translation.gameState.worldOverlays.randomRegions[0].id = "land:0:rect:3"
	assert_equal(translated, expected_translation, "explicit record updates map the recorded choice while preserving every unrelated state and RNG field")
	assert_equal(legacy_envelope.to_data(), legacy_choices, "choice translation preserves the original envelope")
	assert_true(translator.translate(legacy_envelope, record_pair.merged({"simpleSlots": {}}, true), "a".repeat(64)).is_empty(), "an ambiguous choice update fails without guessing a native slot")
	var malformed_roots: Array[Dictionary] = []
	malformed_roots.append({"name": "unknown field", "data": valid_root.merged({"unexpected": true})})
	malformed_roots.append({"name": "invalid JPEG preview", "data": valid_root.merged({"mapPreviewJpeg": "bm90IGEganBlZw=="})})
	malformed_roots.append({"name": "invalid imported artwork", "data": valid_root.merged({"characterArt": [{"id": "character-art:portrait:" + "0".repeat(64), "kind": "portrait", "group": "Fixture", "label": "Invalid PNG", "png": "YmFk"}]})})
	var missing_field := valid_root.duplicate(true)
	missing_field.erase("rulesVersion")
	malformed_roots.append({"name": "missing required field", "data": missing_field})
	malformed_roots.append({"name": "unsupported version", "data": valid_root.merged({"formatVersion": 4}, true)})
	for rule_data: Dictionary in [{}, {"freeTargetingCancellation": "yes"}, {"freeTargetingCancellation": false, "unknown": false}]:
		malformed_roots.append({"name": "malformed adventure rules", "data": valid_root.merged({"gameState": first.game_state.to_data().merged({"adventureRules": rule_data}, true)}, true)})
	for malformed: Dictionary in malformed_roots:
		assert_equal(SaveEnvelope.from_data(malformed["data"]), null, "save v9 root rejects %s" % malformed["name"])
	first.game_state.party.add_character(CharacterState.new("preview.hero", "Mira", 10, 10))
	first.game_state.experience_multiplier = 1.0 / 3.0
	var repository := SaveRepository.new(TEST_ROOT)
	var preview_jpeg := Image.create_empty(320, 320, false, Image.FORMAT_RGB8).save_jpg_to_buffer(0.72)
	assert_true(repository.save(campaign_id, "quick", first, preview_jpeg), "the first preview save is installed with its 320×320 JPEG")
	assert_true(repository.set_active_slot(campaign_id, "C") and SaveRepository.new(TEST_ROOT).active_slot(campaign_id) == "C", "the active A–J slot survives repository restart")
	assert_false(repository.set_active_slot(campaign_id, "K"), "an out-of-range slot cannot become the Quick Save target")
	var second := save_round_trip(first)
	second.game_state.clock.advance_minutes(95)
	assert_true(repository.save(campaign_id, "quick", second, preview_jpeg), "the second save rotates the first into a backup")
	var mismatch_data: Dictionary = save_data(first)
	mismatch_data["packageHash"] = "f".repeat(64)
	var mismatch := SaveEnvelope.from_data(mismatch_data)
	assert_true(repository.save(campaign_id, "mismatch", mismatch), "package mismatch remains a valid untrusted save record")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(campaign_path))
	var legacy_data: Dictionary = save_data(first)
	legacy_data["formatVersion"] = 4
	var legacy := FileAccess.open(campaign_path.path_join("legacy.r2save"), FileAccess.WRITE)
	legacy.store_string(JSON.stringify(legacy_data))
	legacy.close()
	var corrupt := FileAccess.open(campaign_path.path_join("broken.r2save"), FileAccess.WRITE)
	corrupt.store_string("{not-json")
	corrupt.close()
	var previews := repository.list_previews(campaign_id, loaded.content.package_hash)
	assert_equal(previews.size(), 5, "primary, backup, mismatch, incompatible, and corrupt records are indexed independently")
	var current := _preview(previews, "quick", SaveSlotPreviewScript.PRIMARY)
	var backup := _preview(previews, "quick", SaveSlotPreviewScript.BACKUP)
	var wrong_package := _preview(previews, "mismatch", SaveSlotPreviewScript.PRIMARY)
	var incompatible := _preview(previews, "legacy", SaveSlotPreviewScript.PRIMARY)
	var broken := _preview(previews, "broken", SaveSlotPreviewScript.PRIMARY)
	assert_true([backup, wrong_package, incompatible, broken].all(func(preview: RefCounted) -> bool: return preview != null), "backup, mismatch, incompatible and corrupt previews are present")
	if current != null:
		assert_equal([current.status, current.can_load, current.realmz_day, current.realmz_hour, current.realmz_minute, current.map_id, current.character_names, current.map_preview_jpeg], [SaveSlotPreviewScript.VALID, true, 1, 1, 35, "land:0", ["Mira"], preview_jpeg], "current preview derives detached campaign facts and JPEG without mutating the session")
	if backup != null:
		assert_equal([backup.status, backup.can_load, backup.realmz_hour, backup.realmz_minute, backup.map_preview_jpeg], [SaveSlotPreviewScript.VALID, true, 0, 0, preview_jpeg], "backup retains the previous committed boundary and map JPEG")
	if wrong_package != null:
		assert_equal([wrong_package.status, wrong_package.can_load], [SaveSlotPreviewScript.PACKAGE_MISMATCH, false], "package mismatch is visible but cannot be loaded")
	if incompatible != null:
		assert_equal([incompatible.status, incompatible.can_load, incompatible.error_message], [SaveSlotPreviewScript.INCOMPATIBLE, false, "Save format v4 is incompatible with Realmz Rebuilt save v10."], "legacy saves receive an explicit compatibility-cut message")
	if broken != null:
		assert_equal([broken.status, broken.can_load], [SaveSlotPreviewScript.CORRUPT, false], "corrupt saves are visible but cannot be loaded")
	var loaded_backup := repository.load_backup(campaign_id, "quick", loaded.content.package_hash)
	assert_not_null(loaded_backup, "a validated backup can be restored without rewriting the save pair")
	if loaded_backup != null:
		assert_equal([loaded_backup.game_state.clock.total_minutes(), var_to_bytes(loaded_backup.game_state.experience_multiplier), PartySetupRules.scale_experience_by_multiplier(600, loaded_backup.game_state.experience_multiplier)], [0, var_to_bytes(first.game_state.experience_multiplier), 200], "backup loading preserves the previous boundary and exact fractional reward multiplier")
	assert_true(repository.load(campaign_id, "mismatch", loaded.content.package_hash) == null and repository.last_error.contains("identity"), "ordinary load continues to reject mismatched immutable content")
	assert_true(repository.load(campaign_id, "legacy", loaded.content.package_hash) == null and repository.last_error == "Save format v4 is incompatible with Realmz Rebuilt save v10.", "ordinary load reports the intentional save compatibility cut")
	var original_before := FileAccess.get_sha256(campaign_path.path_join("quick.r2save"))
	var backup_before := FileAccess.get_sha256(campaign_path.path_join("quick.r2save.bak"))
	var update_copy := SaveEnvelope.from_data(save_data(first).merged({"mapPreviewJpeg": Marshalls.raw_to_base64(preview_jpeg)}))
	assert_true(repository.save_new_copy(campaign_id, "updated", update_copy), "an explicit copy installs into a separate empty slot")
	assert_equal(repository.load(campaign_id, "updated", loaded.content.package_hash).to_data(), update_copy.to_data(), "the copied save round-trips every state and RNG field")
	assert_true(repository.save_new_copy(campaign_id, "updated", update_copy), "retrying the same completed copy is idempotent")
	assert_false(repository.save_new_copy(campaign_id, "updated", SaveEnvelope.from_data(save_data(second))), "a different copy cannot overwrite the first completed copy")
	assert_equal([FileAccess.get_sha256(campaign_path.path_join("quick.r2save")), FileAccess.get_sha256(campaign_path.path_join("quick.r2save.bak")), FileAccess.file_exists(campaign_path.path_join("updated.r2save.bak"))], [original_before, backup_before, false], "copy retries and collisions preserve the original, backup, and copied-slot backup boundary")
	var named_path := campaign_path.path_join("named-slot.r2save")
	var named := FileAccess.open(named_path, FileAccess.WRITE)
	named.store_string(JSON.stringify(save_data(first)))
	named.close()
	var other_campaign := "save-party-other-campaign"
	var other_path := TEST_ROOT.path_join(other_campaign)
	_reset_files(other_path, ["Archive-slot.r2save"])
	var other_data: Dictionary = save_data(first)
	other_data["campaignId"] = other_campaign
	var other_envelope := SaveEnvelope.from_data(other_data)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(other_path))
	var other_file := FileAccess.open(other_path.path_join("Archive-slot.r2save"), FileAccess.WRITE)
	other_file.store_string(JSON.stringify(other_envelope.to_data()))
	other_file.close()
	var external_path := TEST_ROOT.path_join("external-party.r2save")
	_reset_files(TEST_ROOT, ["external-party.r2save"])
	var external_file := FileAccess.open(external_path, FileAccess.WRITE)
	external_file.store_string(JSON.stringify(save_data(first)))
	external_file.close()
	var party_sources := repository.list_party_sources()
	var quick_source := _party_source(party_sources, campaign_id, "quick", &"primary")
	var quick_backup_source := _party_source(party_sources, campaign_id, "quick", &"backup")
	var named_source := _party_source(party_sources, campaign_id, "named-slot", &"primary")
	var other_source := _party_source(party_sources, other_campaign, "Archive-slot", &"primary")
	var legacy_source := _party_source(party_sources, campaign_id, "legacy", &"primary")
	var broken_source := _party_source(party_sources, campaign_id, "broken", &"primary")
	assert_true(quick_source != null and quick_backup_source != null and named_source != null and other_source != null, "party-source enumeration includes primary, backup, named slots, and another campaign directory")
	assert_true(legacy_source != null and legacy_source.error.contains("v4") and legacy_source.envelope == null, "older saves remain visible with an incompatibility error")
	assert_true(broken_source != null and broken_source.error.contains("corrupt") and broken_source.envelope == null, "corrupt saves remain visible with an error")
	if quick_source != null:
		assert_true(quick_source.is_valid() and quick_source.party_names == ["Mira"] and quick_source.source_file_hash == original_before, "valid party sources expose detached party facts and exact primary-file SHA-256")
		var reread := repository.read_party_source(quick_source)
		assert_true(reread.is_valid() and reread.source_file_hash == original_before, "rereading a selected source returns the same current file hash")
	if quick_backup_source != null:
		assert_true(quick_backup_source.is_valid() and quick_backup_source.source_file_hash == backup_before, "backup party sources expose the exact backup-file SHA-256")
	var external_source := repository.read_external_party_source(external_path)
	assert_true(external_source.is_valid() and external_source.source_kind == &"external" and external_source.source_file_hash == FileAccess.get_sha256(external_path), "external save reads use strict decoding and hash the exact source bytes")
	external_file = FileAccess.open(external_path, FileAccess.WRITE)
	external_file.store_string(JSON.stringify(save_data(second)))
	external_file.close()
	var changed_external := repository.read_party_source(external_source)
	assert_true(changed_external.is_valid() and changed_external.source_file_hash != external_source.source_file_hash and changed_external.envelope.game_state.clock.total_minutes() == second.game_state.clock.total_minutes(), "rereading an external selector observes changed content and recomputes its hash")
	assert_equal([FileAccess.get_sha256(campaign_path.path_join("quick.r2save")), FileAccess.get_sha256(campaign_path.path_join("quick.r2save.bak")), FileAccess.get_file_as_string(campaign_path.path_join("active-slot")), FileAccess.file_exists(campaign_path.path_join("active-slot.bak"))], [original_before, backup_before, "C", false], "party-source enumeration and rereads leave the original save pair and active-slot record unchanged")
	var rotation_path := campaign_path.path_join("rotation.r2save"); var third := save_round_trip(second); third.game_state.clock.advance_minutes(5)
	assert_true(repository.save(campaign_id, "rotation", first) and repository.save(campaign_id, "rotation", second), "the rotation slot holds one primary and one backup")
	DirAccess.rename_absolute(ProjectSettings.globalize_path(rotation_path + ".bak"), ProjectSettings.globalize_path(rotation_path + ".bak.rotation")); DirAccess.rename_absolute(ProjectSettings.globalize_path(rotation_path), ProjectSettings.globalize_path(rotation_path + ".bak"))
	assert_true(repository.save(campaign_id, "rotation", third), "a save after an interrupted backup rotation recovers instead of permanently refusing the slot")
	assert_equal([repository.load(campaign_id, "rotation", loaded.content.package_hash).game_state.clock.total_minutes(), repository.load_backup(campaign_id, "rotation", loaded.content.package_hash).game_state.clock.total_minutes(), FileAccess.file_exists(rotation_path + ".bak.rotation")], [third.game_state.clock.total_minutes(), second.game_state.clock.total_minutes(), false], "recovery restores the interrupted primary before rotating it into the single backup")
	var incomplete := save_round_trip(second); incomplete.is_complete = false; var rotation_before := FileAccess.get_sha256(rotation_path)
	assert_equal([repository.save(campaign_id, "rotation", incomplete), FileAccess.get_sha256(rotation_path)], [false, rotation_before], "a snapshot whose live continuation failed to detach is refused instead of saved without it")


func _preview(previews: Array, slot_id: String, source: StringName) -> SaveSlotPreview:
	for preview: SaveSlotPreview in previews:
		if preview.slot_id == slot_id and preview.source == source:
			return preview
	return null


func _party_source(sources: Array[SavePartySource], campaign: String, slot_id: String, source_kind: StringName) -> SavePartySource:
	for source: SavePartySource in sources:
		if source.campaign_id == campaign and source.slot_id == slot_id and source.source_kind == source_kind:
			return source
	return null


func _reset_files(campaign_path: String, file_names: Array[String]) -> void:
	for file_name: String in file_names:
		var path := campaign_path.path_join(file_name)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
