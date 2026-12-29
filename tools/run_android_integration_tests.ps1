<#
.SYNOPSIS
Run Android integration tests against the selected Runtime backend.

.DESCRIPTION
Builds an isolated test APK and verifies its package with Android SDK aapt2
before installing it on the selected device. Requires Python on PATH.
The production Javet and native hosts run together by default. The private
Node process requires arm64-v8a and uses Core CLI's private import inbox.
The native-only and hybrid source tests use dedicated app-private inboxes.
Start the corresponding host with flutter test test_driver/lan_sync/<host>_test.dart.
Android targets (without _test.dart) map to hosts as follows.
  android_paired_sync_cross_device          -> paired_sync_cross_device_host
  android_paired_sync_runtime_receive       -> paired_sync_cross_device_runtime_host
  android_paired_sync_many_development_plugins -> paired_sync_many_development_plugins_host
Run each paired sync test separately with -Target, -CrossDeviceAddress and
-CrossDevicePort after starting its Windows host. Use the port printed by
that host. For the bulk plugin transfer, first start the Windows test with
--dart-define=MGREAD_EXPECTED_PLUGIN_COUNT=<count> and
--dart-define=MGREAD_EXPECTED_PLUGIN_IDS=<comma-separated IDs> from the
expected active development packages (at least 50 distinct mgread.id values).
Pass the host's printed MGREAD_MANY_DEVELOPMENT_IDS as -ExpectedPluginIds.
Results are saved per target.
#>
[CmdletBinding(DefaultParameterSetName = 'Single')]
param(
    [Parameter(Mandatory)]
    [ValidateSet('127.0.0.1:7555', 'emulator-5556')]
    [string]$DeviceId,

    [Parameter(ParameterSetName = 'Single')]
    [ValidatePattern('^integration_test[\\/].+\.dart$')]
    [string]$Target = 'integration_test/android_plugin_runtime_test.dart',

    [Parameter(Mandatory, ParameterSetName = 'All')]
    [switch]$All,

    [Parameter(ParameterSetName = 'Single')]
    [ValidateNotNullOrEmpty()]
    [string]$CrossDeviceAddress,

    [Parameter(ParameterSetName = 'Single')]
    [ValidateRange(1, 65535)]
    [int]$CrossDevicePort,

    [Parameter(ParameterSetName = 'Single')]
    [ValidateNotNullOrEmpty()]
    [string]$ExpectedPluginIds,

    [ValidateRange(1, 3600)]
    [int]$TimeoutSeconds = 600,

    [ValidateSet('debug', 'profile')]
    [string]$BuildMode = 'debug',

    [ValidateSet('javet', 'node-process', 'native', 'hybrid')]
    [string]$AndroidBackend = 'javet',

    # Optional explicit proxy for tests that read MGREAD_TEST_HTTP_PROXY.
    [string]$HttpProxy = ''
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$runtimeNodeRoot = Join-Path $projectRoot 'packages/mg_read_node_runtime/tools/node-v26.10.0-win-x64'
$runtimeNpm = Join-Path $runtimeNodeRoot 'npm.cmd'
$runtimeNode = Join-Path $runtimeNodeRoot 'node.exe'
$nativeTestTarget = 'integration_test/android_native_source_test.dart'
$hybridTestTarget = 'integration_test/android_hybrid_source_test.dart'
$bulkSyncTarget = 'integration_test/android_paired_sync_many_development_plugins_test.dart'
$pairedSyncTargets = @(
    'integration_test/android_paired_sync_cross_device_test.dart',
    'integration_test/android_paired_sync_runtime_receive_test.dart',
    $bulkSyncTarget
)

# Device fixtures use these isolated packages for their own data and assertions.
function Get-IntegrationTestSuffix([string]$TestPath) {
    switch -Wildcard ([IO.Path]::GetFileName($TestPath)) {
        'android_aisishuwu_*_test.dart' { return 'alicereadqa' }
        'android_source_dialog_test.dart' { return 'xmverify' }
        'companion_*_qa_test.dart' { return 'companionqa' }
        'torrent_video_playback_test.dart' { return 'btqa' }
        'tv_discovery_auto_pagination_test.dart' { return 'tvpaginationqa' }
        'tv_native_video_playback_test.dart' { return 'tvdecodeqa' }
        'tv_update_prompt_motion_test.dart' { return 'tvpromptqa' }
        'tv_*_test.dart' { return 'tvqa' }
        'mumu_release_smoke_test.dart' { return 'tvqa' }
        default { return 'integrationqa' }
    }
}

$Target = $Target.Replace('\', '/')
if ($AndroidBackend -eq 'native') {
    if ($All -or $Target -ne $nativeTestTarget) {
        throw "The native backend is isolated to '$nativeTestTarget'. Select that target and omit -All. No test was started."
    }
}
elseif ($AndroidBackend -eq 'hybrid') {
    if ($All -or $Target -ne $hybridTestTarget) {
        throw "The hybrid backend test is '$hybridTestTarget'. Select that target and omit -All. No test was started."
    }
}
elseif ($Target -eq $nativeTestTarget) {
    throw "'$nativeTestTarget' requires -AndroidBackend native. No test was started."
}
elseif ($Target -eq $hybridTestTarget) {
    throw "'$hybridTestTarget' requires -AndroidBackend hybrid. No test was started."
}

if ($Target -in $pairedSyncTargets) {
    if ([string]::IsNullOrWhiteSpace($CrossDeviceAddress) -or -not $CrossDevicePort) {
        throw "Start the Windows host for '$Target' and supply -CrossDeviceAddress and -CrossDevicePort."
    }
    $syncDefines = @{
        MGREAD_CROSS_DEVICE_ADDRESS = $CrossDeviceAddress
        MGREAD_CROSS_DEVICE_PORT = "$CrossDevicePort"
    }
    if ($Target -eq $bulkSyncTarget) {
        $ids = @($ExpectedPluginIds -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Sort-Object -CaseSensitive -Unique)
        if ($ids.Count -lt 50) {
            throw "Supply -ExpectedPluginIds with at least 50 distinct IDs from the Windows host."
        }
        $syncDefines.MGREAD_EXPECTED_PLUGIN_COUNT = "$($ids.Count)"
        $syncDefines.MGREAD_EXPECTED_PLUGIN_IDS = $ids -join ','
    }
}

$adb = Get-Command adb -ErrorAction Stop
$deviceStateOutput = & $adb.Source -s $DeviceId get-state 2>$null | Out-String
$deviceStateExitCode = $LASTEXITCODE
$deviceState = $deviceStateOutput.Trim()
if ($deviceStateExitCode -ne 0 -or $deviceState -ne 'device') {
    throw "Android emulator '$DeviceId' is not connected and ready. Start it yourself, then rerun this command."
}
if ($AndroidBackend -eq 'node-process') {
    $deviceAbi = (& $adb.Source -s $DeviceId shell getprop ro.product.cpu.abi | Out-String).Trim()
    $deviceAbiList = (& $adb.Source -s $DeviceId shell getprop ro.product.cpu.abilist | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or 'arm64-v8a' -notin $deviceAbiList.Split(',')) {
        throw "Android Node process tests require arm64-v8a support; '$DeviceId' reports '$deviceAbiList'."
    }
    if ($deviceAbi -ne 'arm64-v8a' -and $BuildMode -eq 'debug') {
        throw "Android Node process tests on an arm64-translating emulator require -BuildMode profile so the APK is arm64-only."
    }
}

$avdName = if ($DeviceId -eq '127.0.0.1:7555') {
    'user-approved-local-android-target'
}
else {
    $previousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $avdName = (& $adb.Source -s $DeviceId emu avd name 2>$null | Out-String).Trim()
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($avdName)) {
        # `emulator-5556` is explicitly allowlisted above and was confirmed by
        # the caller. Some emulator-compatible Android hosts expose a device
        # shell but not the optional AVD console command.
        $avdName = 'user-approved-emulator-5556'
    }
    $avdName
}
if ([string]::IsNullOrWhiteSpace($avdName) -or $avdName -match 'unknown command') {
    throw "'$DeviceId' is not a connected user-approved Android test target. No test was started."
}

if ($All) {
    # Helpers and the release benchmark are not flutter drive entrypoints.
    Write-Host 'Run paired sync targets separately with -Target, -CrossDeviceAddress and -CrossDevicePort. See Get-Help for bulk transfer.'
    $targets = Get-ChildItem -LiteralPath (Join-Path $projectRoot 'integration_test') -Filter '*_test.dart' -File -Recurse |
        ForEach-Object { $_.FullName.Substring($projectRoot.Length + 1).Replace('\', '/') } |
        Where-Object { $_ -notin @($nativeTestTarget, $hybridTestTarget) -and $_ -notin $pairedSyncTargets } |
        Sort-Object
}
else {
    $targets = @($Target)
}

if ($targets.Count -eq 0) {
    throw 'No Integration Test targets were found. No test was started.'
}

if ($AndroidBackend -ne 'native' -and -not (Test-Path -LiteralPath $runtimeNpm -PathType Leaf)) {
    throw 'The pinned Runtime npm toolchain is unavailable. No Android test was started.'
}
if ($AndroidBackend -in @('native', 'hybrid')) {
    $nativeProject = Join-Path $projectRoot 'plugins/sources/aisishuwu-native'
    $version = Select-String -LiteralPath (Join-Path $nativeProject 'Cargo.toml') -Pattern '^version\s*=\s*"([^"]+)"' |
        Select-Object -First 1
    if (-not $version) { throw 'Native test plugin version is missing.' }
    $nativePackageName = "aisishuwu-native-$($version.Matches[0].Groups[1].Value).mgplugin"
    $nativePluginArtifact = Join-Path $nativeProject "dist/$nativePackageName"
    if (-not (Test-Path -LiteralPath $nativePluginArtifact -PathType Leaf)) {
        throw "The native Android test plugin '$nativePluginArtifact' is unavailable. Build the package artifact first. No test was started."
    }
}

$runId = Get-Date -Format 'yyyyMMdd-HHmmss'
$artifactDirectory = Join-Path $projectRoot "artifacts/integration-tests/$runId"
New-Item -ItemType Directory -Force -Path $artifactDirectory | Out-Null

$developmentPluginArtifacts = @()
$pluginSourceDirectories = @()
if ($AndroidBackend -ne 'native' -and ($All -or $targets -contains 'integration_test/android_plugin_runtime_test.dart')) {
    $pluginSourceDirectories += Join-Path $projectRoot 'plugins/sources/aisishuwu'
}
$originalPath = $env:PATH
if ($AndroidBackend -ne 'native') {
    try {
        $env:PATH = "$runtimeNodeRoot;$env:PATH"
        foreach ($pluginSourceDirectory in $pluginSourceDirectories) {
        $packageJsonPath = Join-Path $pluginSourceDirectory 'package.json'
        $packageJson = Get-Content -LiteralPath $packageJsonPath -Raw | ConvertFrom-Json
        $packageMode = [string]$packageJson.mgread.packageMode
        $artifactSuffix = switch ($packageMode) {
            'archive' { '.mgplugin' }
            'single-file' { '.mgplugin.js' }
            default { throw "Unsupported MgRead package mode '$packageMode' for '$($packageJson.mgread.id)'." }
        }
        $artifactName = "$($packageJson.mgread.id)-$($packageJson.version)$artifactSuffix"
        Push-Location $pluginSourceDirectory
        try {
            & $runtimeNpm run verify
            if ($LASTEXITCODE -ne 0) {
                throw "Android test plugin packaging failed for '$($packageJson.mgread.id)'."
            }
        }
        finally {
            Pop-Location
        }
        $artifactPath = Join-Path $pluginSourceDirectory "artifacts/$artifactName"
        if (-not (Test-Path -LiteralPath $artifactPath -PathType Leaf)) {
            throw "Android test plugin artifact '$artifactName' was not created."
        }
        $developmentPluginArtifacts += Get-Item -LiteralPath $artifactPath
        }
    }
    finally {
        $env:PATH = $originalPath
    }
}

$embeddedFixtureTargets = @('integration_test/android_javet_import_startup_test.dart', 'integration_test/android_runtime_proxy_test.dart')
$inboxFixtureTargets = @('integration_test/android_browser_session_test.dart', 'integration_test/android_plugin_runtime_test.dart', $hybridTestTarget)
if ($All -or $targets[0] -in ($embeddedFixtureTargets + $inboxFixtureTargets)) {
    $fixturePath = Join-Path $artifactDirectory 'org.mgread.android-runtime-fixture-1.0.0.mgplugin.js'
    & $runtimeNode (Join-Path $projectRoot 'tools/build_android_runtime_fixture.mjs') $fixturePath
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $fixturePath -PathType Leaf)) {
        throw 'Android Runtime fixture packaging failed.'
    }
    if ($All -or $targets[0] -in $inboxFixtureTargets) {
        $developmentPluginArtifacts += Get-Item -LiteralPath $fixturePath
    }
    if ($All -or $targets[0] -in $embeddedFixtureTargets) {
        # The base64 fixture exceeds the Windows batch command-line limit.
        $fixtureDefines = Join-Path $artifactDirectory 'fixture-defines.json'
        @{ MGREAD_TEST_ARTIFACT_BASE64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($fixturePath)) } |
            ConvertTo-Json | Set-Content -LiteralPath $fixtureDefines -Encoding ascii
    }
}
$originalOutputDirectory = $env:FLUTTER_TEST_OUTPUTS_DIR
$testExitCode = 0
$nativeRunSuffix = "$runId-$PID"
$nativeInboxRelativePath = "files/mgread-native/inbox/integration-tests/$nativeRunSuffix"
$nativePackagePath = $null
$apkLock = $null
$nativeDeviceTemporaryPath = $null
$hybridNodeInboxRelativePath = "files/mgread-runtime/import-inbox/integration-tests/$nativeRunSuffix"
$hybridNodePackageName = 'org.mgread.android-runtime-fixture-1.0.0.mgplugin.js'
$hybridNodePackageRelativePath = "$hybridNodeInboxRelativePath/$hybridNodePackageName"
$hybridNodePackagePath = $null

try {
    Push-Location $projectRoot
    foreach ($testTarget in $targets) {
        $suffix = Get-IntegrationTestSuffix $testTarget
        $androidApplicationId = "com.mgread.mg_read.$suffix"
        $targetName = ($testTarget -replace '[^A-Za-z0-9._-]', '_') -replace '\.dart$', ''
        $testArtifactDirectory = Join-Path $artifactDirectory $targetName
        New-Item -ItemType Directory -Force -Path $testArtifactDirectory | Out-Null
        $env:FLUTTER_TEST_OUTPUTS_DIR = $testArtifactDirectory
        $result = [ordered]@{
            deviceId = $DeviceId
            avdName = $avdName
            androidBackend = $AndroidBackend
            applicationId = $androidApplicationId
            target = $testTarget
            buildMode = $BuildMode
            startedAt = (Get-Date).ToUniversalTime().ToString('o')
            status = 'running'
        }

        Write-Host "Running Android Integration Test on user-provided $DeviceId ($avdName): $testTarget"
        $buildModeFlag = "--$BuildMode"
        $buildArguments = @('build', 'apk', $buildModeFlag, '--target', $testTarget, '--no-pub', "--dart-define=MGREAD_APPLICATION_ID_SUFFIX=$suffix")
        if ($testTarget -in $embeddedFixtureTargets -or $testTarget -eq 'integration_test/android_source_dialog_test.dart') {
            $buildArguments += '--dart-define=MGREAD_TEST_DIRECT_IMPORTS=true'
        }
        if ($testTarget -in $embeddedFixtureTargets) {
            $buildArguments += "--dart-define-from-file=$fixtureDefines"
        }
        if ($testTarget -in $pairedSyncTargets) {
            $syncPath = Join-Path $testArtifactDirectory 'paired-sync-defines.json'
            [IO.File]::WriteAllText($syncPath, ($syncDefines | ConvertTo-Json))
            $buildArguments += "--dart-define-from-file=$syncPath"
        }
        if (-not [string]::IsNullOrWhiteSpace($HttpProxy)) {
            $buildArguments += "--dart-define=MGREAD_TEST_HTTP_PROXY=$HttpProxy"
        }
        if ($AndroidBackend -eq 'node-process') {
            $buildArguments += @('--target-platform', 'android-arm64', '--dart-define=MGREAD_TEST_ANDROID_NODE_PROCESS=true')
        }
        elseif ($AndroidBackend -in @('native', 'hybrid')) {
            $nativePackageRelativePath = "$nativeInboxRelativePath/$nativePackageName"
            $nativeImportPath = "/data/user/0/$androidApplicationId/$nativePackageRelativePath"
            $buildArguments += "--dart-define=MGREAD_TEST_NATIVE_IMPORT_PATH=$nativeImportPath"
            if ($AndroidBackend -eq 'native') {
                $buildArguments += '--dart-define=MGREAD_NATIVE_RUNTIME=true'
            }
            else {
                $hybridNodeImportPath = "/data/user/0/$androidApplicationId/$hybridNodePackageRelativePath"
                $buildArguments += @(
                    '--dart-define=MGREAD_TEST_DIRECT_IMPORTS=true',
                    "--dart-define=MGREAD_TEST_NODE_IMPORT_PATH=$hybridNodeImportPath"
                )
            }
            if ($BuildMode -eq 'profile') {
                $buildArguments += @('--target-platform', 'android-arm64')
            }
        }
        & flutter @buildArguments
        if ($LASTEXITCODE -ne 0) {
            throw "Android Integration Test APK build failed for '$testTarget'."
        }
        $testApk = Join-Path $projectRoot "build/app/outputs/flutter-apk/app-$BuildMode.apk"
        # Another build shares this output path. Keep the verified file open
        # for reading only through both adb install and flutter drive on Windows.
        $apkLock = [IO.File]::OpenRead($testApk)
        & python (Join-Path $PSScriptRoot 'verify_android_test_apk.py') $testApk $androidApplicationId
        if ($LASTEXITCODE -ne 0) {
            throw "APK identity check failed for '$testTarget'. Nothing was installed."
        }
        & $adb.Source -s $DeviceId install -r -t $testApk
        if ($LASTEXITCODE -ne 0) {
            throw "Android Integration Test APK installation failed for '$testTarget'."
        }
        if ($AndroidBackend -in @('native', 'hybrid')) {
            $nativePackagePath = "/data/user/0/$androidApplicationId/$nativePackageRelativePath"
            $nativeDeviceTemporaryPath = "/data/local/tmp/mgread-native-$nativeRunSuffix.mgplugin"
            & $adb.Source -s $DeviceId shell run-as $androidApplicationId mkdir -p $nativeInboxRelativePath
            if ($LASTEXITCODE -ne 0) {
                throw 'The private native test inbox could not be created.'
            }
            & $adb.Source -s $DeviceId push $nativePluginArtifact $nativeDeviceTemporaryPath
            if ($LASTEXITCODE -ne 0) {
                throw 'ADB could not stage the native test package.'
            }
            & $adb.Source -s $DeviceId shell run-as $androidApplicationId cp $nativeDeviceTemporaryPath $nativePackagePath
            if ($LASTEXITCODE -ne 0) {
                throw 'The Android application could not receive the native test package.'
            }
            & $adb.Source -s $DeviceId shell rm -f $nativeDeviceTemporaryPath
            if ($LASTEXITCODE -ne 0) {
                throw 'The temporary ADB native package could not be removed.'
            }
        }
        if ($AndroidBackend -ne 'native') {
            $inboxPath = if ($AndroidBackend -eq 'hybrid') {
                $hybridNodeInboxRelativePath
            } elseif ($AndroidBackend -eq 'node-process') {
                'files/mgread-runtime/data/import-inbox'
            } else {
                'files/mgread-runtime/import-inbox'
            }
            & $adb.Source -s $DeviceId shell run-as $androidApplicationId mkdir -p $inboxPath
            if ($LASTEXITCODE -ne 0) {
                throw 'The debug application plugin inbox could not be created.'
            }
            foreach ($pluginArtifact in $developmentPluginArtifacts) {
                $deviceTemporaryPath = "/data/local/tmp/$($pluginArtifact.Name)"
                $applicationInboxPath = "$inboxPath/$($pluginArtifact.Name)"
                & $adb.Source -s $DeviceId push $pluginArtifact.FullName $deviceTemporaryPath
                if ($LASTEXITCODE -ne 0) {
                    throw "ADB could not push '$($pluginArtifact.Name)'."
                }
                & $adb.Source -s $DeviceId shell run-as $androidApplicationId rm -f $applicationInboxPath
                if ($LASTEXITCODE -ne 0) {
                    throw "The previous Android test plugin '$($pluginArtifact.Name)' could not be cleared."
                }
                & $adb.Source -s $DeviceId shell run-as $androidApplicationId cp $deviceTemporaryPath $applicationInboxPath
                if ($LASTEXITCODE -ne 0) {
                    throw "The Android application could not receive '$($pluginArtifact.Name)'."
                }
                & $adb.Source -s $DeviceId shell rm -f $deviceTemporaryPath
                if ($LASTEXITCODE -ne 0) {
                    throw "The temporary ADB plugin '$($pluginArtifact.Name)' could not be removed."
                }
            }
            if ($AndroidBackend -eq 'hybrid') {
                $hybridNodePackagePath = $hybridNodePackageRelativePath
            }
        }
        $driveArguments = @(
            'drive',
            '--device-id', $DeviceId,
            '--target', $testTarget,
            '--driver', 'test_driver/android_integration_test.dart',
            '--use-application-binary', $testApk,
            '--timeout', $TimeoutSeconds,
            '--no-pub',
            '--keep-app-running'
        )
        if ($BuildMode -eq 'profile') {
            $driveArguments += '--profile'
        }
        & flutter @driveArguments
        $commandExitCode = $LASTEXITCODE
        $apkLock.Dispose()
        $apkLock = $null
        $result.exitCode = $commandExitCode
        $result.completedAt = (Get-Date).ToUniversalTime().ToString('o')
        $result.status = if ($commandExitCode -eq 0) { 'passed' } else { 'failed' }
        $result | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $testArtifactDirectory 'result.json') -Encoding utf8

        if ($commandExitCode -ne 0) {
            $testExitCode = $commandExitCode
            break
        }
    }
}
finally {
    if ($null -ne $apkLock) { $apkLock.Dispose() }
    if ($null -ne $nativePackagePath) {
        try {
            & $adb.Source -s $DeviceId shell run-as $androidApplicationId rm -f $nativePackageRelativePath
            & $adb.Source -s $DeviceId shell run-as $androidApplicationId rmdir $nativeInboxRelativePath
        }
        catch {
            Write-Warning 'The unique native test inbox cleanup did not complete.'
        }
    }
    if ($null -ne $nativeDeviceTemporaryPath) {
        try {
            & $adb.Source -s $DeviceId shell rm -f $nativeDeviceTemporaryPath
        }
        catch {
            Write-Warning 'The temporary ADB native package cleanup did not complete.'
        }
    }
    if ($null -ne $hybridNodePackagePath) {
        try {
            & $adb.Source -s $DeviceId shell run-as $androidApplicationId rm -f $hybridNodePackagePath
            & $adb.Source -s $DeviceId shell run-as $androidApplicationId rmdir $hybridNodeInboxRelativePath
        }
        catch {
            Write-Warning 'The unique Node test inbox cleanup did not complete.'
        }
    }
    Pop-Location
    $env:FLUTTER_TEST_OUTPUTS_DIR = $originalOutputDirectory
}

Write-Host "Integration Test artifacts: $artifactDirectory"
if ($testExitCode -ne 0) {
    exit $testExitCode
}
