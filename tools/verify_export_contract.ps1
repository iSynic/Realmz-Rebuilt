$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$presetPath = Join-Path $repoRoot "export_presets.cfg"
$projectPath = Join-Path $repoRoot "project.godot"
$addonConfigPath = Join-Path $repoRoot "addons\godot_mcp\plugin.cfg"
$schemaPath = Join-Path $repoRoot "contracts\realmz2\realmz2-package.schema.json"
$schemaHashPath = Join-Path $repoRoot "contracts\realmz2\realmz2-package.schema.sha256"
$featureSchemaPath = Join-Path $repoRoot "contracts\realmz2\realmz2-feature-report.schema.json"
$featureSchemaHashPath = Join-Path $repoRoot "contracts\realmz2\realmz2-feature-report.schema.sha256"
$fixtureRoot = Join-Path $repoRoot "tests\fixtures\packages"
$fixtureManifestPath = Join-Path $fixtureRoot "fixture-provenance.json"
$noticePath = Join-Path $repoRoot "THIRD_PARTY_NOTICES.txt"
$ciPath = Join-Path $repoRoot ".github\workflows\ci.yml"
$releaseWorkflowPath = Join-Path $repoRoot ".github\workflows\release.yml"

$importerInputs = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'scenario-importer-inputs.json') | ConvertFrom-Json
if ($null -ne $importerInputs.sourceUpdate) {
    $update = $importerInputs.sourceUpdate
    $updateFile = [string]$update.file
    if ([string]::IsNullOrWhiteSpace($updateFile) -or $updateFile -in @('.', '..') -or $updateFile -match '[/\\:]' -or $update.baseCommit -cne $importerInputs.source.commit) { throw 'The converter source update has an invalid local filename or base identity.' }
    if ((Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $updateFile) -Algorithm SHA256).Hash.ToLowerInvariant() -cne $update.sha256) { throw 'The converter source update differs from its pinned bytes.' }
}

$recoveryPath = Join-Path $repoRoot "src\storage\characters\character-rule-recovery.json"
$recoveryIdentity = Get-Content -Raw -LiteralPath (Join-Path $repoRoot "src\storage\characters\character_vault_recovery_catalog.gd")
$recoveryPin = [regex]::Match($recoveryIdentity, 'const SHA256 := "([0-9a-f]{64})"').Groups[1].Value
if (-not $recoveryPin -or (Get-FileHash -LiteralPath $recoveryPath -Algorithm SHA256).Hash.ToLowerInvariant() -ne $recoveryPin) {
    throw "Character rule recovery catalog failed its committed identity pin."
}

if (-not (Test-Path -LiteralPath $presetPath)) {
    throw "export_presets.cfg is required."
}

& "$PSScriptRoot\ui-assets\verify-application-icon.ps1"

$preset = Get-Content -Raw -LiteralPath $presetPath
$presetSections = [regex]::Matches($preset, '(?ms)^\[preset\.\d+\]\s*(.*?)(?=^\[preset\.\d+(?:\.options)?\]|\z)')
$expectedPresets = [ordered]@{
    "Windows Desktop" = "Windows Desktop"
    "Linux" = "Linux"
    "macOS" = "macOS"
}
foreach ($expected in $expectedPresets.GetEnumerator()) {
    $section = $presetSections | Where-Object { $_.Groups[1].Value -match ('(?m)^name="' + [regex]::Escape($expected.Key) + '"$') } | Select-Object -First 1
    if ($null -eq $section) {
        throw "Missing release export preset $($expected.Key)."
    }
    $body = $section.Groups[1].Value
    if ($body -notmatch ('(?m)^platform="' + [regex]::Escape($expected.Value) + '"$') -or $body -notmatch '(?m)^script_export_mode=2$') {
        throw "Release preset $($expected.Key) must target $($expected.Value) with compiled script export."
    }
    foreach ($requiredExclusion in @("addons/godot_mcp/**", "addons/realmz_builder/**", "tests/**", "tools/**", "docs/**", "contracts/**", "artifacts/**", ".references/**", ".github/**", ".mcp.json", "**/AGENTS.md", "README.md", "CONTRIBUTING.md", "src/storage/packages/bundled_campaigns/program-restoration.json", "src/storage/packages/bundled_campaigns/program-inventory.json", "src/storage/packages/bundled_campaigns/program-audit-findings.json", "src/storage/packages/bundled_campaigns/complete-records.json", "src/storage/packages/bundled_campaigns/complete-records-inventory.json", "src/storage/packages/bundled_campaigns/complete-records-baseline.provenance.json")) {
        if (-not $body.Contains($requiredExclusion)) {
            throw "Release preset $($expected.Key) must exclude $requiredExclusion"
        }
    }
    foreach ($requiredBundledFile in @("LICENSE", "THIRD_PARTY_NOTICES.txt", "src/ui/shared/assets/classic-application-media.json", "src/ui/shared/assets/classic-media/**", "src/storage/packages/application/realmz-classic-application-library.realmz2", "src/storage/characters/realmz-classic-starter-characters.json", "src/storage/characters/character-rule-recovery.json")) {
        if ($body -notmatch ('(?m)^include_filter="[^"]*' + [regex]::Escape($requiredBundledFile) + '[^"]*"$')) {
            throw "Release preset $($expected.Key) must include $requiredBundledFile"
        }
    }
}

if (-not (Test-Path -LiteralPath $noticePath -PathType Leaf)) {
    throw "The release must carry THIRD_PARTY_NOTICES.txt."
}
$notice = Get-Content -Raw -LiteralPath $noticePath
foreach ($requiredNotice in @("Realmz copyright 1994 by Tim Phillips", "CC-BY-NC-SA", "491816ad60037394f92c428e99c004494d3c28b3", "linearly rendered to 48000 Hz", "Castle's playback algorithm")) {
    if (-not $notice.Contains($requiredNotice)) {
        throw "THIRD_PARTY_NOTICES.txt is missing required integrated-media provenance: $requiredNotice"
    }
}
foreach ($starterNotice in @("Classic Realmz 7.1.2 starter characters", "Kevlar: 6a5124c03e41977002d93fcfbc52d206c84e4b0b1948a84bcaf41052aa5b41a2", "Vormale: 440e0b9cb675f7cc68553ab3414b830bb8d1889518e095ba4e16d00805f957f5", "GPL")) {
    if (-not $notice.Contains($starterNotice)) { throw "THIRD_PARTY_NOTICES.txt is missing release-license/starter provenance: $starterNotice" }
}

$macOptions = [regex]::Match($preset, '(?ms)^\[preset\.2\.options\]\s*(.*?)(?=^\[preset\.\d+|\z)').Groups[1].Value
if ($macOptions -notmatch '(?m)^binary_format/architecture="universal"$' -or $macOptions -notmatch '(?m)^texture_format/etc2_astc=true$') {
    throw "The universal macOS release preset must enable ETC2/ASTC texture import."
}
$projectSettings = Get-Content -Raw -LiteralPath $projectPath
if ($projectSettings -notmatch '(?m)^config/features=PackedStringArray\("4\.7", "Mobile"\)$' -or $projectSettings -notmatch '(?m)^renderer/rendering_method="mobile"$') {
    throw "Native releases must default to Godot's Mobile RenderingDevice path; Compatibility remains an explicit launch override."
}
if ($projectSettings -notmatch '(?m)^textures/vram_compression/import_etc2_astc=true$') {
    throw "The project must import ETC2/ASTC textures for universal macOS export."
}
if ($projectSettings -notmatch '(?m)^config/version="\d+(?:\.\d+)*"$') {
    throw "The cross-platform release version must use the numeric format required by macOS export."
}
if ($projectSettings -match '(?m)^\s*[^;\r\n]*addons/godot_mcp/.*_service\.gd') {
    throw "Release project settings must not retain development-only MCP runtime autoloads."
}

if (-not (Test-Path -LiteralPath $ciPath -PathType Leaf)) {
    throw "The native release CI matrix is missing."
}
# Shared native export steps live in composite actions; each workflow must
# call them, and their text counts as part of that workflow's contract.
$nativeActionPath = Join-Path $repoRoot ".github/actions/native-runtime/action.yml"
$lfsActionPath = Join-Path $repoRoot ".github/actions/lfs-pull/action.yml"
foreach ($actionPath in @($nativeActionPath, $lfsActionPath)) {
    if (-not (Test-Path -LiteralPath $actionPath -PathType Leaf)) { throw "Release CI composite action is missing: $actionPath" }
}
$nativeAction = Get-Content -Raw -LiteralPath $nativeActionPath
if (-not (Get-Content -Raw -LiteralPath $lfsActionPath).Contains("git lfs pull")) { throw "The cached LFS action must pull every LFS object." }
$ciSource = Get-Content -Raw -LiteralPath $ciPath
foreach ($callerContract in @("uses: ./.github/actions/native-runtime", "uses: ./.github/actions/lfs-pull")) {
    if (-not $ciSource.Contains($callerContract)) { throw "Release CI must call its shared composite action: $callerContract" }
}
$ci = $ciSource + "`n" + $nativeAction
foreach ($artifactPath in @("dist/windows", "dist/linux", "dist/macos")) {
    if (-not $ci.Contains("artifactPath: $artifactPath")) { throw "Release CI does not upload the complete $artifactPath directory." }
}
foreach ($requiredStep in @("verify_release_artifact.ps1", "Launch exported Windows runtime", "Launch exported Linux runtime", "Launch exported macOS runtime", 'path: ${{ matrix.artifactPath }}')) {
    if (-not $ci.Contains($requiredStep)) { throw "Release CI is missing required artifact/native-smoke contract: $requiredStep" }
}
foreach ($requiredCiContract in @("fetch-depth: 1", "verify_public_source.ps1", "Realmz Rebuilt.exe", "Realmz Rebuilt.x86_64", "Realmz Rebuilt.zip", "realmz-rebuilt-windows-x86_64", "realmz-rebuilt-linux-x86_64", "realmz-rebuilt-macos-universal")) {
    if (-not $ci.Contains($requiredCiContract)) { throw "Release CI is missing required public-release contract: $requiredCiContract" }
}
if (-not (Test-Path -LiteralPath $releaseWorkflowPath -PathType Leaf)) { throw "The tag draft-prerelease workflow is missing." }
$releaseSource = Get-Content -Raw -LiteralPath $releaseWorkflowPath
foreach ($promotionContract in @('prepare_release_assets.py', '--commit "$GITHUB_SHA"', 'actions: read')) {
    if (-not $releaseSource.Contains($promotionContract)) { throw "Tag workflow must promote verified preparation artifacts: $promotionContract" }
}
if ($releaseSource.Contains('uses: ./.github/actions/native-runtime') -or $releaseSource.Contains('verify.ps1')) { throw 'Tag workflow must not rebuild or repeat preparation verification.' }
if ($ciSource -notmatch "branches: \['release/\*\*'\]" -or $ciSource -notmatch '(?m)^  pull_request:') { throw 'CI must run on preparation branches and pull requests without repeating the main fast-forward.' }
if ($releaseSource -notmatch 'softprops/action-gh-release@[0-9a-f]{40} # v3\.') { throw "Tag workflow must pin softprops/action-gh-release v3 to a full commit SHA." }
$releaseWorkflow = $releaseSource
foreach ($requiredReleaseContract in @('tags:', '"v*"', "draft: true", "prerelease: true", "SHA256SUMS", "realmz-rebuilt-windows-x86_64.zip", "realmz-rebuilt-linux-x86_64.tar.gz", "realmz-rebuilt-macos-universal.zip")) {
    if (-not $releaseWorkflow.Contains($requiredReleaseContract)) { throw "Tag workflow is missing required draft-prerelease contract: $requiredReleaseContract" }
}
foreach ($existingReleaseContract in @('Inspect existing release state', 'Refresh existing release assets', "if: steps.release_state.outputs.exists == 'true'", "if: steps.release_state.outputs.exists == 'false'", 'draft: ${{ steps.release_state.outputs.draft }}', 'prerelease: ${{ steps.release_state.outputs.prerelease }}', 'make_latest: ${{ steps.release_state.outputs.make_latest }}', 'fail_on_unmatched_files: true')) {
    if (-not $releaseWorkflow.Contains($existingReleaseContract)) { throw "Tag workflow is missing existing-release preservation: $existingReleaseContract" }
}
foreach ($workflow in @($ci)) {
    $exportMatrix = [regex]::Match($workflow, '(?ms)^  (?:export|build):\r?\n.*?^    runs-on:').Value
    foreach ($platformKey in @('WINDOWS_X86_64', 'LINUX_X86_64', 'MACOS')) {
        foreach ($variableKind in @('URL', 'SHA256')) {
            $variable = "SCENARIO_IMPORTER_${platformKey}_${variableKind}"
            if (-not $exportMatrix.Contains($variable)) { throw "The native export job matrix must define $variable; another job's matrix cannot supply it." }
        }
    }
    foreach ($windowsSmokeContract in @('$quotedLog =', '-ArgumentList "--headless --quit-after 2 --log-file $quotedLog"')) {
        if (-not $workflow.Contains($windowsSmokeContract)) { throw "Windows native smoke must preserve an absolute log path as one quoted argument: $windowsSmokeContract" }
    }
    foreach ($importerContract in @("install_scenario_importer.ps1", "compact_scenario_importer.py pack", "SCENARIO_IMPORTER_WINDOWS_X86_64_URL", "SCENARIO_IMPORTER_WINDOWS_X86_64_SHA256", "SCENARIO_IMPORTER_LINUX_X86_64_URL", "SCENARIO_IMPORTER_LINUX_X86_64_SHA256", "SCENARIO_IMPORTER_MACOS_URL", "SCENARIO_IMPORTER_MACOS_SHA256", "-ImporterRoot `$importerRoot", "Contents/MacOS/importer")) {
        if (-not $workflow.Contains($importerContract)) { throw "Native release workflow is missing scenario importer packaging contract: $importerContract" }
    }
}

Write-Host "Windows, Linux, and macOS release export contracts verified."

if (Test-Path -LiteralPath $addonConfigPath) {
    $addonConfig = Get-Content -Raw -LiteralPath $addonConfigPath
    if ($addonConfig -notmatch 'version="1\.16\.0"') {
        throw "Godot MCP Pro must remain pinned to addon version 1.16.0."
    }
    Write-Host "Godot MCP Pro addon version verified."
} else {
    Write-Host "Godot MCP Pro is not vendored in this source tree; export exclusion verified."
}

if (-not (Test-Path -LiteralPath $schemaPath) -or -not (Test-Path -LiteralPath $schemaHashPath)) {
    throw "The mirrored Realmz 2.0 package schema and expected hash are required."
}
$expectedSchemaHash = (Get-Content -Raw -LiteralPath $schemaHashPath).Trim().ToLowerInvariant()
$actualSchemaHash = (Get-FileHash -LiteralPath $schemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actualSchemaHash -ne $expectedSchemaHash) {
    throw "Realmz 2.0 schema mirror drift: expected $expectedSchemaHash, found $actualSchemaHash."
}
Write-Host "Realmz 2.0 schema mirror hash verified."
$schemaV4Path = Join-Path $repoRoot "contracts/realmz2/realmz2-package-v4.schema.json"
$schemaV4HashPath = Join-Path $repoRoot "contracts/realmz2/realmz2-package-v4.schema.sha256"
$expectedV4Hash = (Get-Content -Raw -LiteralPath $schemaV4HashPath).Trim()
if ((Get-FileHash -LiteralPath $schemaV4Path -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expectedV4Hash) {
    throw "Realmz 2.0 schema v4 mirror drift."
}
$repositorySource = Get-Content -Raw -LiteralPath (Join-Path $repoRoot "src/storage/packages/package_repository.gd")
if (-not $repositorySource.Contains($expectedV4Hash) -or -not $repositorySource.Contains($expectedSchemaHash)) {
    throw "Runtime schema identities do not match both contract mirrors."
}
$schemaV5Path = Join-Path $repoRoot "contracts/realmz2/realmz2-package-v5.schema.json"
$expectedV5Hash = (Get-Content -Raw -LiteralPath (Join-Path $repoRoot "contracts/realmz2/realmz2-package-v5.schema.sha256")).Trim()
if ((Get-FileHash -LiteralPath $schemaV5Path -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expectedV5Hash -or -not $repositorySource.Contains($expectedV5Hash)) {
    throw "Realmz 2.0 schema v5 mirror or runtime identity drift."
}
$schemaV6Path = Join-Path $repoRoot "contracts/realmz2/realmz2-package-v6.schema.json"
$expectedV6Hash = (Get-Content -Raw -LiteralPath (Join-Path $repoRoot "contracts/realmz2/realmz2-package-v6.schema.sha256")).Trim()
if ((Get-FileHash -LiteralPath $schemaV6Path -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expectedV6Hash -or -not $repositorySource.Contains($expectedV6Hash)) {
    throw "Realmz 2.0 schema v6 mirror or runtime identity drift."
}
$schemaV7Path = Join-Path $repoRoot "contracts/realmz2/realmz2-package-v7.schema.json"
$expectedV7Hash = (Get-Content -Raw -LiteralPath (Join-Path $repoRoot "contracts/realmz2/realmz2-package-v7.schema.sha256")).Trim()
if ((Get-FileHash -LiteralPath $schemaV7Path -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expectedV7Hash -or -not $repositorySource.Contains($expectedV7Hash)) {
    throw "Realmz 2.0 schema v7 mirror or runtime identity drift."
}
$schemaV8Path = Join-Path $repoRoot "contracts/realmz2/realmz2-package-v8.schema.json"
$expectedV8Hash = (Get-Content -Raw -LiteralPath (Join-Path $repoRoot "contracts/realmz2/realmz2-package-v8.schema.sha256")).Trim()
if ((Get-FileHash -LiteralPath $schemaV8Path -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expectedV8Hash -or -not $repositorySource.Contains($expectedV8Hash)) {
    throw "Realmz 2.0 schema v8 mirror or runtime identity drift."
}
$schemaV9Path = Join-Path $repoRoot "contracts/realmz2/realmz2-package-v9.schema.json"
$expectedV9Hash = (Get-Content -Raw -LiteralPath (Join-Path $repoRoot "contracts/realmz2/realmz2-package-v9.schema.sha256")).Trim()
if ((Get-FileHash -LiteralPath $schemaV9Path -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expectedV9Hash -or -not $repositorySource.Contains($expectedV9Hash)) {
    throw "Realmz 2.0 schema v9 mirror or runtime identity drift."
}

if (-not (Test-Path -LiteralPath $featureSchemaPath) -or -not (Test-Path -LiteralPath $featureSchemaHashPath)) {
    throw "The mirrored Realmz 2.0 feature-report schema and expected hash are required."
}
$expectedFeatureSchemaHash = (Get-Content -Raw -LiteralPath $featureSchemaHashPath).Trim().ToLowerInvariant()
$actualFeatureSchemaHash = (Get-FileHash -LiteralPath $featureSchemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actualFeatureSchemaHash -ne $expectedFeatureSchemaHash) {
    throw "Realmz 2.0 feature-report schema mirror drift: expected $expectedFeatureSchemaHash, found $actualFeatureSchemaHash."
}
Write-Host "Realmz 2.0 feature-report schema mirror hash verified."

& "$PSScriptRoot\analyze_gameplay_feature_reports.ps1" -SelfTest

if (-not (Test-Path -LiteralPath $fixtureManifestPath)) {
    throw "The synthetic package fixture provenance record is required."
}
$fixtureManifest = Get-Content -Raw -LiteralPath $fixtureManifestPath | ConvertFrom-Json
foreach ($fixtureName in @("realmz2-synthetic-fixture.realmz2", "realmz2-synthetic-tampered.realmz2")) {
    if (-not (Test-Path -LiteralPath (Join-Path $fixtureRoot $fixtureName))) {
        throw "Missing synthetic package fixture $fixtureName."
    }
}
$packageHash = (Get-FileHash -LiteralPath (Join-Path $fixtureRoot "realmz2-synthetic-fixture.realmz2") -Algorithm SHA256).Hash.ToLowerInvariant()
$negativeHash = (Get-FileHash -LiteralPath (Join-Path $fixtureRoot "realmz2-synthetic-tampered.realmz2") -Algorithm SHA256).Hash.ToLowerInvariant()
if ($packageHash -ne $fixtureManifest.package_sha256 -or $negativeHash -ne $fixtureManifest.negative_fixture_sha256) {
    throw "Synthetic Realmz 2.0 fixture bytes do not match their provenance record."
}
$packageBytes = (Get-Item -LiteralPath (Join-Path $fixtureRoot "realmz2-synthetic-fixture.realmz2")).Length
$negativeBytes = (Get-Item -LiteralPath (Join-Path $fixtureRoot "realmz2-synthetic-tampered.realmz2")).Length
$assignment = @($fixtureManifest.resource_assignments)
if ($fixtureManifest.schema_sha256 -ne $expectedSchemaHash -or $fixtureManifest.commercial_payload -ne $false -or $fixtureManifest.fixture_id -ne "realmz2-synthetic-compiler-preservation-v30") {
    throw "Synthetic fixture provenance does not match the runtime schema/copyright contract."
}
if ($packageBytes -ne [long]$fixtureManifest.package_bytes -or $negativeBytes -ne [long]$fixtureManifest.negative_fixture_bytes -or $assignment.Count -ne 1 -or $assignment[0].asset_id -ne "dungeon-top-down-302" -or $assignment[0].resource_type -ne "PICT" -or $assignment[0].resource_id -ne 302) {
    throw "Synthetic fixture provenance does not preserve its explicit scenario resource-key migration."
}
Write-Host "Synthetic Realmz 2.0 fixture provenance verified."
