## Validates and loads package repository data at the immutable package boundary.

class_name PackageRepository
extends RefCounted

const EXPECTED_SCHEMA_HASH: String = "05ced7b000683f53e6220b9ac8f7d41c801e7e2c78c874287c2ae694b585273d"
const SCHEMA_V4_HASH: String = "78b1e34503fd44fe7ce79d8225f09e36f303e8bf6c62dfbe3145472c5feaf307"
const SCHEMA_V5_HASH: String = "ab3aca6322599dc348e48ddf82cffc99568bbbf598927ccba9377b24b396943c"
const SCHEMA_V6_HASH: String = "5f7cbc80444bca4630f2989cfef4339a7c5ea6fe4c3af687f41c43280c33e439"
const SCHEMA_V7_HASH: String = "b6af98b0541dd1bb34e06ca6644c6eb4e898d6da93ceffd4b182ef65339c6750"
const SCHEMA_V8_HASH: String = "457c22de21989bc25495743511ace917adad63ab4a8cb9f8997b70219ad71a1c"
const SCHEMA_V9_HASH: String = "7ee35491006ce6092e5e7527035327b9129467bcf46436bf30d4493be75ee3bb"
const SCHEMA_HASHES: Dictionary = {3: EXPECTED_SCHEMA_HASH, 4: SCHEMA_V4_HASH, 5: SCHEMA_V5_HASH, 6: SCHEMA_V6_HASH, 7: SCHEMA_V7_HASH, 8: SCHEMA_V8_HASH, 9: SCHEMA_V9_HASH}
const DECODER_VERSION: int = 17
const BUNDLED_CAMPAIGN_ROOT: String = "res://src/storage/packages/bundled_campaigns"
const REQUIRED_DOCUMENTS: Array[String] = ["assets/index.json", "content.json", "scenario.json", "world.json"]
const SUPPORTED_CAPABILITIES: Array[String] = [
	"realmz.core.classic-rules-v1",
	"realmz.presentation.content-addressed-media-v1",
	"realmz.presentation.battle-atlas-v1",
	"realmz.presentation.tileset-atlases-v1",
	"realmz.scenario.classic-vm-v1",
	"realmz.scenario.companions-v1",
	"realmz.scenario.deferred-references-v1",
	"realmz.scenario.rule-hooks-v1",
	"realmz.scenario.safe-actions-v1",
	"realmz.scenario.safe-exploration-v1",
	"realmz.scenario.status-effects-v1",
	"realmz.world.topology-v2",
]
const DEFERRED_PACKAGE_CAPABILITIES: Array[String] = [
	"realmz.scenario.gdscript-actions-v1",
]

var _last_error: String = ""
var _package_cache := PackageGraphCache.new()
var _receipt_store := PackageInstallReceiptStore.new([EXPECTED_SCHEMA_HASH, SCHEMA_V4_HASH, SCHEMA_V5_HASH, SCHEMA_V6_HASH, SCHEMA_V7_HASH, SCHEMA_V8_HASH, SCHEMA_V9_HASH], DECODER_VERSION, ApplicationLibraryIdentity.PACKAGE_HASH)
var _archive_reader := PackageArchiveReader.new()
var _document_cache := PackageDocumentCache.new(EXPECTED_SCHEMA_HASH, DECODER_VERSION)
var _manifest_discovery := PackageManifestDiscovery.new(SCHEMA_HASHES, SUPPORTED_CAPABILITIES, DEFERRED_PACKAGE_CAPABILITIES, _archive_reader)
var _media_validator := PackageMediaValidatorResolver.new()
var _domain_assembler := PackageDomainAssembler.new()
var _application_content: RealmzContent
var _application_media_assets: Array[MediaAsset] = []


func set_application_content(content: RealmzContent, media_assets: Array[MediaAsset] = []) -> void:
	if _application_content == content and _application_media_assets == media_assets:
		return
	_application_content = content
	_application_media_assets.assign(media_assets)
	_receipt_store.set_application_package_hash(content.package_hash if content != null else ApplicationLibraryIdentity.PACKAGE_HASH)
	_package_cache.clear()


func promote_installed_package(path: String) -> void:
	var receipt := _receipt_store.read(path)
	if receipt.is_empty() or _receipt_store.requires_application_revalidation:
		return
	var cache_key := _receipt_store.cache_key(path, receipt)
	if _package_cache.get_result(cache_key) != null:
		_package_cache.promote(cache_key)
		return
	if _receipt_store.validate_archive_sha256(receipt, _archive_reader.sha256_file(path)):
		_package_cache.promote(cache_key)


func retained_package_count() -> int:
	return _package_cache.retained_count()


func close() -> void:
	_package_cache.clear()


func load_package(path: String, progress_callback: Callable = Callable(), cancel_callback: Callable = Callable()) -> PackageLoadResult:
	_last_error = ""
	if _cancel_requested(cancel_callback):
		return PackageLoadResult.failed(&"package_cancelled", "Package operation cancelled.")
	_report_progress(progress_callback, &"opening", 0, 1)
	var archive := ZIPReader.new()
	var open_error := _archive_reader.open_bounded(archive, path)
	if open_error != OK:
		return PackageLoadResult.failed("package_open_failed", _archive_reader.last_error if not _archive_reader.last_error.is_empty() else "Could not open package '%s' (error %d)." % [path, open_error])
	var result := _load_open_archive(archive, path, progress_callback, cancel_callback)
	archive.close()
	if result.is_ok():
		_report_progress(progress_callback, &"complete", 1, 1)
	return result


func prepare_setup(path: String, cache_root: String, cancelled: Callable = Callable()) -> PackageSetupResult:
	return PackageSetupReader.new().read(path, cache_root, _application_content, _application_media_assets, cancelled)


func load_bundled_package(path: String, expected_campaign_id: String, expected_package_hash: String) -> PackageLoadResult:
	_last_error = ""
	if expected_campaign_id.is_empty() or not _safe_path_component(expected_campaign_id) or not _is_sha256(expected_package_hash):
		return PackageLoadResult.failed(&"bundled_package_identity_invalid", "The bundled package identity is invalid.")
	var cache_key := "bundled:%s:%s:%s:%d" % [ProjectSettings.globalize_path(path).simplify_path(), expected_package_hash, EXPECTED_SCHEMA_HASH, DECODER_VERSION]
	var cached := _package_cache.get_result(cache_key)
	if cached != null:
		return cached
	var archive := ZIPReader.new()
	var open_error := archive.open(path)
	if open_error != OK:
		return PackageLoadResult.failed(&"package_open_failed", "Could not open bundled package '%s' (error %d)." % [path, open_error])
	# This immutable package is generated by Providence and its identity is pinned
	# in the application source. Release signing protects the shipped bytes, so
	# startup verifies the canonical manifest identity but does not rehash every
	# bundled portrait and combat icon on every launch.
	var trusted_identity := {
		"campaignId": expected_campaign_id,
		"packageHash": expected_package_hash,
	}
	var result := _load_open_archive(archive, path, Callable(), Callable(), trusted_identity)
	archive.close()
	if result.is_ok():
		_package_cache.retain_candidate(cache_key, result)
	return result


func install_package(source_path: String, install_root: String = "user://packages", progress_callback: Callable = Callable(), cancel_callback: Callable = Callable()) -> PackageInstallResult:
	if _is_bundled_campaign_path(source_path):
		return _install_bundled_campaign(source_path, install_root, progress_callback, cancel_callback)
	var installed_source := _load_installed_package(source_path, install_root, progress_callback, cancel_callback)
	if installed_source != null:
		if installed_source.is_ok():
			_report_progress(progress_callback, &"complete", 1, 1)
			return PackageInstallResult.succeeded(source_path, installed_source)
		return PackageInstallResult.failed(installed_source.error_code, installed_source.error_message)
	_report_progress(progress_callback, &"validating-source", 0, 1)
	var root_error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(install_root))
	if root_error != OK:
		return PackageInstallResult.failed("package_install_directory_failed", "Could not create the package installation directory (error %d)." % root_error)
	var staged_path := _staging_path(install_root, "source")
	var result := _install_staged_source(source_path, staged_path, install_root, progress_callback, cancel_callback)
	_delete_file(staged_path)
	return result


func _install_staged_source(source_path: String, staged_path: String, install_root: String, progress_callback: Callable, cancel_callback: Callable) -> PackageInstallResult:
	var source := _load_staged_copy(source_path, staged_path, progress_callback, cancel_callback)
	if not source.is_ok():
		return PackageInstallResult.failed(source.error_code, source.error_message)
	if _cancel_requested(cancel_callback):
		return PackageInstallResult.failed(&"package_cancelled", "Package operation cancelled.")
	if not _safe_path_component(source.content.campaign_id):
		return PackageInstallResult.failed("campaign_path_unsafe", "Campaign ID cannot be used as a portable installation path.")
	var campaign_root := install_root.trim_suffix("/").path_join(source.content.campaign_id)
	var create_error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(campaign_root))
	if create_error != OK:
		return PackageInstallResult.failed("package_install_directory_failed", "Could not create the package installation directory (error %d)." % create_error)
	var target_path := campaign_root.path_join("%s.realmz2" % source.content.package_hash)
	if FileAccess.file_exists(target_path):
		return _resolve_existing_install(source_path, target_path, install_root, source, progress_callback, cancel_callback)
	return _commit_package_install(staged_path, target_path, source, progress_callback)


## Validates an app-owned copy of an untrusted archive and records the SHA-256
## of the exact bytes validation read. Hashing the source again afterward would
## miss a file swapped between validation and hashing.
func _load_staged_copy(source_path: String, staged_path: String, progress_callback: Callable, cancel_callback: Callable) -> PackageLoadResult:
	var source_bytes := FileAccess.get_file_as_bytes(source_path)
	if source_bytes.is_empty():
		return PackageLoadResult.failed("package_install_read_failed", "Could not read the source package for installation.")
	var archive_sha256 := _archive_reader.sha256(source_bytes)
	var copy_failure := _write_verified_copy(source_bytes, archive_sha256, staged_path)
	if copy_failure != null:
		return copy_failure
	var result := load_package(staged_path, progress_callback, cancel_callback)
	if result.is_ok():
		result.archive_sha256 = archive_sha256
	return result


func _write_verified_copy(source_bytes: PackedByteArray, archive_sha256: String, staged_path: String) -> PackageLoadResult:
	var staged := FileAccess.open(staged_path, FileAccess.WRITE)
	if staged == null:
		return PackageLoadResult.failed("package_install_write_failed", "Could not open the temporary package installation file.")
	staged.store_buffer(source_bytes)
	staged.flush()
	staged.close()
	var staged_bytes := FileAccess.get_file_as_bytes(staged_path)
	if staged_bytes.size() != source_bytes.size() or _archive_reader.sha256(staged_bytes) != archive_sha256:
		return PackageLoadResult.failed("package_install_readback_failed", "Temporary package installation failed byte-for-byte readback validation.")
	return null


func _is_bundled_campaign_path(path: String) -> bool:
	var normalized := path.simplify_path()
	return normalized.get_base_dir() == BUNDLED_CAMPAIGN_ROOT and normalized.get_extension() == "realmz2"


## Bundled campaigns ship inside the application, which already vouches for
## their bytes, so selecting one loads it on the trusted path instead of
## repeating external-package integrity checks. Saves still bind to an
## immutable user-owned copy that outlives this application version.
func _install_bundled_campaign(source_path: String, install_root: String, progress_callback: Callable, cancel_callback: Callable) -> PackageInstallResult:
	_report_progress(progress_callback, &"opening", 0, 1)
	var archive := ZIPReader.new()
	if archive.open(source_path) != OK:
		return PackageInstallResult.failed(&"package_open_failed", "Could not open bundled package '%s'." % source_path)
	var manifest_value: Variant = _archive_reader.read_document(archive, "manifest.json")
	archive.close()
	if not manifest_value is Dictionary:
		return PackageInstallResult.failed(&"package_open_failed", "Bundled package '%s' has no readable manifest." % source_path)
	var manifest: Dictionary = manifest_value
	var campaign_id := str(manifest.get("campaignId", ""))
	var package_hash := str(manifest.get("packageHash", ""))
	if not _safe_path_component(campaign_id) or not _is_sha256(package_hash):
		return PackageInstallResult.failed(&"bundled_package_identity_invalid", "The bundled package identity is invalid.")
	var target_path := install_root.trim_suffix("/").path_join(campaign_id).path_join("%s.realmz2" % package_hash)
	var installed := _load_installed_package(target_path, install_root, progress_callback, cancel_callback)
	if installed != null and (installed.is_ok() or installed.error_code == &"package_cancelled"):
		if installed.is_ok():
			return PackageInstallResult.succeeded(target_path, installed)
		return PackageInstallResult.failed(installed.error_code, installed.error_message)
	if _cancel_requested(cancel_callback):
		return PackageInstallResult.failed(&"package_cancelled", "Package operation cancelled.")
	_report_progress(progress_callback, &"constructing-content", 0, 1)
	var loaded := load_bundled_package(source_path, campaign_id, package_hash)
	if not loaded.is_ok():
		return PackageInstallResult.failed(loaded.error_code, loaded.error_message)
	if _cancel_requested(cancel_callback):
		return PackageInstallResult.failed(&"package_cancelled", "Package operation cancelled.")
	_report_progress(progress_callback, &"copying-package", 0, 1)
	var preserved := _preserve_bundled_copy(source_path, target_path, install_root, loaded)
	if preserved.is_ok():
		_report_progress(progress_callback, &"complete", 1, 1)
	return preserved


## Saves bind to exact package bytes, so a bundled revision keeps an immutable
## receipted copy that later application versions can still open.
func _preserve_bundled_copy(source_path: String, target_path: String, install_root: String, loaded: PackageLoadResult) -> PackageInstallResult:
	var source_bytes := FileAccess.get_file_as_bytes(source_path)
	if source_bytes.is_empty():
		return PackageInstallResult.failed("package_install_read_failed", "Could not read the source package for installation.")
	loaded.archive_sha256 = _archive_reader.sha256(source_bytes)
	var create_error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target_path.get_base_dir()))
	if create_error != OK:
		return PackageInstallResult.failed("package_install_directory_failed", "Could not create the package installation directory (error %d)." % create_error)
	if FileAccess.file_exists(target_path):
		if _archive_reader.sha256_file(target_path) != loaded.archive_sha256:
			return PackageInstallResult.failed("package_install_collision", "An invalid package already occupies the immutable installation path.")
	else:
		var staged_path := _staging_path(install_root, "bundled")
		var copy_failure := _write_verified_copy(source_bytes, loaded.archive_sha256, staged_path)
		var rename_error := OK if copy_failure != null else DirAccess.rename_absolute(ProjectSettings.globalize_path(staged_path), ProjectSettings.globalize_path(target_path))
		_delete_file(staged_path)
		if copy_failure != null:
			return PackageInstallResult.failed(copy_failure.error_code, copy_failure.error_message)
		if rename_error != OK:
			return PackageInstallResult.failed("package_install_commit_failed", "Could not atomically install the bundled package (error %d)." % rename_error)
	if not _receipt_store.write(target_path, loaded.content, loaded.archive_sha256, loaded.schema_hash):
		return PackageInstallResult.failed("package_receipt_write_failed", "Could not write the bundled package installation receipt.")
	var located := _located_at(loaded, target_path)
	var receipt := _receipt_store.read(target_path)
	if not receipt.is_empty():
		_package_cache.retain_candidate(_receipt_store.cache_key(target_path, receipt), located)
	return PackageInstallResult.succeeded(target_path, located)


func discover_packages(search_roots: Array[String]) -> Array[PackageDiscoveryResult]:
	return _manifest_discovery.discover_packages(search_roots)


func discover_campaigns(search_roots: Array[String]) -> Array[PackageDiscoveryResult]:
	return _manifest_discovery.discover_campaigns(search_roots)


func _same_package_path(left: String, right: String) -> bool:
	return ProjectSettings.globalize_path(left).simplify_path().to_lower() == ProjectSettings.globalize_path(right).simplify_path().to_lower()


func _resolve_existing_install(source_path: String, target_path: String, install_root: String, source: PackageLoadResult, progress_callback: Callable, cancel_callback: Callable) -> PackageInstallResult:
	var same_path := _same_package_path(source_path, target_path)
	if not same_path:
		var existing := _load_installed_package(target_path, install_root, progress_callback, cancel_callback)
		if existing != null:
			return _existing_install_result(target_path, existing, source, progress_callback)
	# A receipt may name only bytes that validation read: the validated source
	# when the occupant still matches it, otherwise a validated occupant copy.
	var validated := source
	if _archive_reader.sha256_file(target_path) != source.archive_sha256:
		if same_path:
			return PackageInstallResult.failed("package_install_source_changed", "The package changed while it was being validated.")
		var staged_path := _staging_path(install_root, "occupant")
		validated = _load_staged_copy(target_path, staged_path, progress_callback, cancel_callback)
		_delete_file(staged_path)
		if not validated.is_ok() or validated.content.package_hash != source.content.package_hash:
			return _existing_install_result(target_path, validated, source, progress_callback)
		if _archive_reader.sha256_file(target_path) != validated.archive_sha256:
			return PackageInstallResult.failed("package_install_source_changed", "The installed package changed while it was being validated.")
	if not _receipt_store.write(target_path, validated.content, validated.archive_sha256, validated.schema_hash):
		return PackageInstallResult.failed("package_receipt_write_failed", "Could not write the validated package installation receipt.")
	return _existing_install_result(target_path, _located_at(validated, target_path), source, progress_callback)


func _existing_install_result(target_path: String, existing: PackageLoadResult, source: PackageLoadResult, progress_callback: Callable) -> PackageInstallResult:
	if existing.is_ok() and existing.content.package_hash == source.content.package_hash:
		_report_progress(progress_callback, &"complete", 1, 1)
		return PackageInstallResult.succeeded(target_path, existing)
	return PackageInstallResult.failed("package_install_collision", "An invalid package already occupies the immutable installation path.")


func _commit_package_install(staged_path: String, target_path: String, source: PackageLoadResult, progress_callback: Callable) -> PackageInstallResult:
	_report_progress(progress_callback, &"copying-package", 0, 1)
	var rename_error := DirAccess.rename_absolute(ProjectSettings.globalize_path(staged_path), ProjectSettings.globalize_path(target_path))
	if rename_error != OK:
		return PackageInstallResult.failed("package_install_commit_failed", "Could not atomically install the verified package (error %d)." % rename_error)
	if not _receipt_store.write(target_path, source.content, source.archive_sha256, source.schema_hash):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(target_path))
		return PackageInstallResult.failed("package_receipt_write_failed", "Could not write the validated package installation receipt.")
	var installed := _located_at(source, target_path)
	var receipt := _receipt_store.read(target_path)
	if not receipt.is_empty():
		_package_cache.retain_candidate(_receipt_store.cache_key(target_path, receipt), installed)
	_report_progress(progress_callback, &"complete", 1, 1)
	return PackageInstallResult.succeeded(target_path, installed)


## Rebinds a validated result's media reads to the archive's installed path.
func _located_at(result: PackageLoadResult, path: String) -> PackageLoadResult:
	var located := PackageLoadResult.succeeded(result.content, PackageMediaCatalog.new(path, result.content.package_hash, result.media.assets()), result.schema_hash)
	located.archive_sha256 = result.archive_sha256
	return located


## Concurrent installs (a background campaign preparation and a foreground
## start) share one install root, so each staged copy needs its own name.
func _staging_path(install_root: String, role: String) -> String:
	return install_root.trim_suffix("/").path_join("%s-%d-%d.installing" % [role, OS.get_thread_caller_id(), Time.get_ticks_usec()])


func _delete_file(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _load_installed_package(path: String, install_root: String, progress_callback: Callable = Callable(), cancel_callback: Callable = Callable()) -> PackageLoadResult:
	if not _is_installed_package_path(path, install_root):
		return null
	var receipt_path := PackageInstallReceiptStore.path_for(path)
	if not FileAccess.file_exists(receipt_path):
		return null
	_report_progress(progress_callback, &"checking-install", 0, 1)
	if _cancel_requested(cancel_callback):
		return PackageLoadResult.failed(&"package_cancelled", "Package operation cancelled.")
	var receipt := _receipt_store.read(path)
	if receipt.is_empty():
		if _receipt_store.last_error.contains("incompatible package decoder"):
			return null
		return PackageLoadResult.failed(&"package_install_receipt_invalid", _receipt_store.last_error if not _receipt_store.last_error.is_empty() else "Installed package receipt is invalid.")
	if _receipt_store.requires_application_revalidation:
		if not _receipt_store.validate_archive_sha256(receipt, _archive_reader.sha256_file(path)):
			return PackageLoadResult.failed(&"package_install_receipt_invalid", _receipt_store.last_error)
		return null
	var cache_key := _receipt_store.cache_key(path, receipt)
	var cached := _package_cache.get_result(cache_key)
	if cached != null:
		_report_progress(progress_callback, &"complete", 1, 1)
		return cached
	var archive_sha256: String = receipt["archiveSha256"]
	var cached_documents: Dictionary = _document_cache.read(path, archive_sha256, receipt["schemaHash"])
	if cached_documents.is_empty():
		_report_progress(progress_callback, &"checking-install-integrity", 0, 1)
		archive_sha256 = _archive_reader.sha256_file(path)
		if not _receipt_store.validate_archive_sha256(receipt, archive_sha256):
			return PackageLoadResult.failed(&"package_install_receipt_invalid", _receipt_store.last_error)
		_report_progress(progress_callback, &"checking-install-integrity", 1, 1)
	else:
		_report_progress(progress_callback, &"restoring-runtime-image", 0, 1)
	if _cancel_requested(cancel_callback):
		return PackageLoadResult.failed(&"package_cancelled", "Package operation cancelled.")
	var archive := ZIPReader.new()
	var open_error := _archive_reader.open_bounded(archive, path)
	if open_error != OK:
		return PackageLoadResult.failed(&"package_open_failed", _archive_reader.last_error if not _archive_reader.last_error.is_empty() else "Could not open installed package '%s' (error %d)." % [path, open_error])
	var result := _load_open_archive(archive, path, progress_callback, cancel_callback, receipt, cached_documents)
	archive.close()
	if result.is_ok():
		_package_cache.retain_candidate(cache_key, result)
		_report_progress(progress_callback, &"complete", 1, 1)
	return result


func _is_installed_package_path(path: String, install_root: String) -> bool:
	var absolute_root := ProjectSettings.globalize_path(install_root).simplify_path().replace("\\", "/").trim_suffix("/").to_lower()
	var absolute_path := ProjectSettings.globalize_path(path).simplify_path().replace("\\", "/").to_lower()
	if not absolute_path.begins_with(absolute_root + "/"):
		return false
	var relative_path := absolute_path.trim_prefix(absolute_root + "/")
	var parts := relative_path.split("/", false)
	if parts.size() != 2 or not _safe_path_component(parts[0]) or not parts[1].ends_with(".realmz2"):
		return false
	return _is_sha256(parts[1].trim_suffix(".realmz2"))


func _receipt_matches_manifest(receipt: Dictionary, manifest: Dictionary) -> bool:
	if receipt.get("schemaHash", manifest["schemaHash"]) != manifest["schemaHash"] or receipt["campaignId"] != manifest["campaignId"] or receipt["packageHash"] != manifest["packageHash"]:
		return _reject("Installed package manifest no longer matches its validated receipt.")
	return true


func _load_open_archive(archive: ZIPReader, source_path: String, progress_callback: Callable = Callable(), cancel_callback: Callable = Callable(), trusted_receipt: Dictionary = {}, cached_documents: Dictionary = {}) -> PackageLoadResult:
	var archive_entries_value: Variant = _archive_reader.entries(archive)
	var archive_entries: Array[String] = []
	if archive_entries_value != null:
		archive_entries = archive_entries_value
	if archive_entries_value == null:
		return _validation_failure()
	var manifest_value: Variant = _archive_reader.read_document(archive, "manifest.json")
	if manifest_value == null:
		return _validation_failure()
	var manifest: Dictionary = manifest_value
	if trusted_receipt.is_empty() and (not _manifest_discovery.validate_structure(manifest, archive_entries) or not _archive_reader.validate_files(manifest, archive, progress_callback, cancel_callback)):
		_last_error = _manifest_discovery.last_error if not _manifest_discovery.last_error.is_empty() else _archive_reader.last_error
		return _validation_failure()
	if not trusted_receipt.is_empty() and (not _manifest_discovery.validate_structure(manifest, archive_entries) or not _receipt_matches_manifest(trusted_receipt, manifest)):
		if not _manifest_discovery.last_error.is_empty():
			_last_error = _manifest_discovery.last_error
		return _validation_failure()
	var document_paths: Array[String] = ["content.json", "world.json", "scenario.json", "assets/index.json"]
	var documents_value: Variant = cached_documents
	if cached_documents.is_empty():
		_report_progress(progress_callback, &"reading-documents", 0, document_paths.size())
		documents_value = _archive_reader.read_documents(archive, document_paths, progress_callback)
	if documents_value == null:
		_last_error = _archive_reader.last_error
		return _validation_failure()
	var documents: Dictionary = documents_value
	var content_document: Dictionary = documents["content.json"]
	var world_document: Dictionary = documents["world.json"]
	var scenario_document: Dictionary = documents["scenario.json"]
	var asset_document: Dictionary = documents["assets/index.json"]
	if not _validate_document_header(content_document, "realmz2.content", int(manifest["schemaVersion"])) or not _validate_document_header(world_document, "realmz2.world", int(manifest["schemaVersion"])) or not _validate_document_header(scenario_document, "realmz2.scenario", int(manifest["schemaVersion"])) or not _validate_document_header(asset_document, "realmz2.assets", int(manifest["schemaVersion"])):
		return _validation_failure()
	if trusted_receipt.is_empty():
		_media_validator.clear_error()
		if not _media_validator.validate_package_assets(asset_document, manifest["files"]):
			_last_error = _media_validator.error_message()
			return _validation_failure()
	var runtime_assets := _media_validator.construct_assets(asset_document)
	if trusted_receipt.is_empty():
		if not _validate_effective_assets(runtime_assets, manifest, content_document, world_document):
			return _validation_failure()
	_report_progress(progress_callback, &"constructing-content", 0, 1)
	var runtime_content := _domain_assembler.assemble(manifest, content_document, world_document, scenario_document, runtime_assets, not trusted_receipt.is_empty(), _application_content, _application_media_assets)
	if runtime_content == null:
		_last_error = _domain_assembler.error_message()
		return _validation_failure()
	if int(manifest["schemaVersion"]) >= 7 and runtime_content.classic_records != null:
		_last_error = PackageClassicRecordBinding.validate_source_receipt(archive, runtime_content.classic_records, runtime_assets)
		if not _last_error.is_empty(): return _validation_failure()
	if cached_documents.is_empty() and trusted_receipt.has("archiveSha256"):
		_document_cache.write(source_path, trusted_receipt["archiveSha256"], documents, manifest["schemaHash"])
	return PackageLoadResult.succeeded(runtime_content, PackageMediaCatalog.new(source_path, manifest["packageHash"], runtime_assets), manifest["schemaHash"])


func _validate_effective_assets(runtime_assets: Array[MediaAsset], manifest: Dictionary, content_document: Dictionary, world_document: Dictionary) -> bool:
	var effective_assets := PackageMediaComposer.compose(runtime_assets, _application_media_assets)
	if not _media_validator.validate_effective_assets(effective_assets):
		_last_error = _media_validator.error_message()
		return false
	if not _media_validator.validate_presentation_capabilities(manifest, content_document, effective_assets):
		_last_error = _media_validator.error_message()
		return false
	if not _media_validator.validate_render_references(effective_assets, world_document, manifest.get("capabilities", []).has("realmz.scenario.deferred-references-v1")):
		_last_error = _media_validator.error_message()
		return false
	return true


static func package_capability_error(capability: Variant) -> String:
	if capability is String and DEFERRED_PACKAGE_CAPABILITIES.has(capability):
		return "Package requires sandboxed GDScript Scenario Actions, but no secure external host is available on this platform."
	if not capability is String or not SUPPORTED_CAPABILITIES.has(capability):
		return "Package requires unknown capability '%s'." % str(capability)
	return ""


func _validate_document_header(document: Dictionary, expected_kind: String, expected_version: int) -> bool:
	if document.get("kind") != expected_kind or _integer(document.get("schemaVersion")) != expected_version:
		return _reject("Package document '%s' has an unsupported header." % expected_kind)
	return true


func _has_fields(value: Dictionary, fields: Array[String], label: String) -> bool:
	for field: String in fields:
		if not value.has(field):
			return _reject("%s is missing required field '%s'." % [label, field])
	return true


func _integer(value: Variant) -> int:
	if value is int:
		return value
	if value is float and is_equal_approx(value, round(value)):
		return int(value)
	return -1


func _is_integer(value: Variant) -> bool:
	return value is int or value is float and is_equal_approx(value, round(value))


func _is_sha256(value: Variant) -> bool:
	if not value is String or value.length() != 64:
		return false
	for character: String in value:
		if not character in "0123456789abcdef":
			return false
	return true


func _safe_path_component(value: String) -> bool:
	if value.is_empty() or value.length() > 128:
		return false
	for index: int in value.length():
		var code := value.unicode_at(index)
		var valid := (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or code == 45 or code == 95
		if not valid:
			return false
	return true


func _reject(message: String) -> bool:
	_last_error = message
	return false


func _validation_failure() -> PackageLoadResult:
	if _last_error == "Package operation cancelled.":
		return PackageLoadResult.failed(&"package_cancelled", _last_error)
	return PackageLoadResult.failed("package_validation_failed", _last_error if not _last_error.is_empty() else "Package validation failed.")


func _report_progress(callback: Callable, phase: StringName, completed: int, total: int) -> void:
	if callback.is_valid():
		callback.call(phase, completed, total)


func _cancel_requested(callback: Callable) -> bool:
	return callback.is_valid() and bool(callback.call())
