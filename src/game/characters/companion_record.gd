## Stores one persistent recruited companion in PartyState.reserve_companions.

class_name CompanionRecord
extends RefCounted

const MAX_COMPANIONS := 64
const MAX_BOND_TAGS := 16
const MAX_NICKNAME_LENGTH := 64
const MAX_TAG_LENGTH := 64
const MAX_CUSTOM_DATA_KEYS := 32
const MAX_CUSTOM_DATA_DEPTH := 2
const MAX_CUSTOM_DATA_BYTES := 2048
const CONTROL_TACTICAL_AI := &"tactical-ai"
const CONTROL_PLAYER := &"player-controlled"
const KO_FAINTED_IN_RESERVE := &"fainted-in-reserve"
const KO_PERMANENT_DEATH := &"permanent-death"
const VALID_CONTROL_MODES: Array[String] = ["tactical-ai", "player-controlled"]
const VALID_KO_POLICIES: Array[String] = ["fainted-in-reserve", "permanent-death"]
const WIRE_FIELDS: Array[String] = [
	"companionId", "monsterState", "nickname", "level", "experience", "bondTags",
	"customData", "activeOnBattlefield", "battlefieldInstanceId", "controlMode",
	"koPolicy", "fainted",
]

var companion_id: String = ""
var monster_state: MonsterState = null
var nickname: String = ""
var level: int = 1
var experience: int = 0
var bond_tags: Array[String] = []
var custom_data: Dictionary = {}
var active_on_battlefield: bool = false
var battlefield_instance_id: String = ""
var control_mode: StringName = CONTROL_TACTICAL_AI
var ko_policy: StringName = KO_FAINTED_IN_RESERVE
var fainted: bool = false


func _init(id: String = "", state: MonsterState = null, display_nickname: String = "", start_level: int = 1, start_xp: int = 0, tags: Array[String] = [], data: Dictionary = {}, mode: StringName = CONTROL_TACTICAL_AI, policy: StringName = KO_FAINTED_IN_RESERVE) -> void:
	companion_id = id
	monster_state = state
	if monster_state != null and not companion_id.is_empty():
		monster_state.companion_id = companion_id
	nickname = display_nickname
	level = maxi(1, start_level)
	experience = maxi(0, start_xp)
	bond_tags.assign(tags)
	custom_data = data.duplicate(true)
	control_mode = mode
	ko_policy = policy


func display_name() -> String:
	if not nickname.is_empty():
		return nickname
	if monster_state != null and not monster_state.name.is_empty():
		return monster_state.name
	return companion_id


func copy() -> CompanionRecord:
	var cloned_monster := monster_state.copy() if monster_state != null else null
	var cloned := CompanionRecord.new(companion_id, cloned_monster, nickname, level, experience, bond_tags.duplicate(), custom_data.duplicate(true), control_mode, ko_policy)
	cloned.active_on_battlefield = active_on_battlefield
	cloned.battlefield_instance_id = battlefield_instance_id
	cloned.fainted = fainted
	return cloned


func to_data() -> Dictionary:
	return {
		"companionId": companion_id,
		"monsterState": {} if monster_state == null else monster_state.to_data(),
		"nickname": nickname,
		"level": level,
		"experience": experience,
		"bondTags": bond_tags.duplicate(),
		"customData": custom_data.duplicate(true),
		"activeOnBattlefield": active_on_battlefield,
		"battlefieldInstanceId": battlefield_instance_id,
		"controlMode": String(control_mode),
		"koPolicy": String(ko_policy),
		"fainted": fainted,
	}


static func from_data(value: Variant) -> CompanionRecord:
	if not value is Dictionary:
		return null
	var data: Dictionary = value
	if not _wire_types_are_valid(data):
		return null
	var comp_id: String = data["companionId"]
	var nick: String = data["nickname"]
	var control_text: String = data["controlMode"]
	var ko_text: String = data["koPolicy"]
	var battlefield_id: String = data["battlefieldInstanceId"]
	var is_active: bool = data["activeOnBattlefield"]
	var is_fainted: bool = data["fainted"]
	var lvl := _integer(data["level"])
	var xp := _integer(data["experience"])
	if comp_id.is_empty() or comp_id.length() > 128 or nick.length() > MAX_NICKNAME_LENGTH or lvl < 1 or lvl > 999 or xp < 0:
		return null
	if not VALID_CONTROL_MODES.has(control_text) or not VALID_KO_POLICIES.has(ko_text):
		return null
	if is_active != (not battlefield_id.is_empty()) or (is_fainted and is_active) or (is_fainted and ko_text == "permanent-death"):
		return null
	var monster := MonsterState.from_data(data["monsterState"])
	if monster == null or monster.companion_id != comp_id:
		return null
	var raw_tags: Array = data["bondTags"]
	var tags_value: Variant = _decode_tags(raw_tags)
	var raw_custom: Dictionary = data["customData"]
	if tags_value == null or not custom_data_is_valid(raw_custom):
		return null
	var tags: Array[String] = tags_value
	var record := CompanionRecord.new(comp_id, monster, nick, lvl, xp, tags, _normalize_dict(raw_custom), StringName(control_text), StringName(ko_text))
	record.active_on_battlefield = is_active
	record.battlefield_instance_id = battlefield_id
	record.fainted = is_fainted
	return record


static func custom_data_is_valid(data: Dictionary) -> bool:
	if data.size() > MAX_CUSTOM_DATA_KEYS or not _custom_value_valid(data, 0):
		return false
	return JSON.stringify(data, "", true).to_utf8_buffer().size() <= MAX_CUSTOM_DATA_BYTES


static func _wire_types_are_valid(data: Dictionary) -> bool:
	if data.size() != WIRE_FIELDS.size():
		return false
	for field: String in WIRE_FIELDS:
		if not data.has(field):
			return false
	return data["companionId"] is String and data["monsterState"] is Dictionary and data["nickname"] is String and data["bondTags"] is Array and data["customData"] is Dictionary and data["activeOnBattlefield"] is bool and data["battlefieldInstanceId"] is String and data["controlMode"] is String and data["koPolicy"] is String and data["fainted"] is bool


static func _decode_tags(values: Array) -> Variant:
	if values.size() > MAX_BOND_TAGS:
		return null
	var result: Array[String] = []
	var seen: Dictionary = {}
	for entry: Variant in values:
		if not entry is String:
			return null
		var tag: String = entry
		if tag.is_empty() or tag.length() > MAX_TAG_LENGTH or seen.has(tag):
			return null
		seen[tag] = true
		result.append(tag)
	return result


static func _custom_value_valid(value: Variant, depth: int) -> bool:
	if value == null or value is bool or value is int or value is String:
		return true
	if value is float:
		var number: float = value
		return is_finite(number)
	if depth >= MAX_CUSTOM_DATA_DEPTH:
		return false
	if value is Array:
		var items: Array = value
		if items.size() > MAX_CUSTOM_DATA_KEYS:
			return false
		for entry: Variant in items:
			if not _custom_value_valid(entry, depth + 1):
				return false
		return true
	if value is Dictionary:
		var map: Dictionary = value
		if map.size() > MAX_CUSTOM_DATA_KEYS:
			return false
		for key: Variant in map.keys():
			if not key is String or not _custom_value_valid(map[key], depth + 1):
				return false
		return true
	return false


static func _normalize_dict(data: Dictionary) -> Dictionary:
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
		return _normalize_dict(map)
	return value


static func _integer(value: Variant) -> int:
	if value is int:
		var integer_val: int = value
		return integer_val
	if value is float:
		var number: float = value
		if is_finite(number) and number == floor(number) and absf(number) <= 9_007_199_254_740_991.0:
			return int(number)
	return -1
