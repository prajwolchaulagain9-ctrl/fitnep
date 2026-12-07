# Run after connecting/unlocking the phone, after an USB reconnect, or whenever
# the app suddenly shows connection errors. Safe to run repeatedly.
param([string]$Device)

$fitnepPorts = 9099, 18080, 3000
$fitnepCandidates = @()
if (Get-Command adb -ErrorAction SilentlyContinue) {
    $fitnepCandidates += (Get-Command adb | Select-Object -ExpandProperty Source)
}
if ($env:ANDROID_HOME) {
    $fitnepCandidates += (Join-Path $env:ANDROID_HOME 'platform-tools/adb.exe')
}
if ($env:ANDROID_SDK_ROOT) {
    $fitnepCandidates += (Join-Path $env:ANDROID_SDK_ROOT 'platform-tools/adb.exe')
}
if ($env:LOCALAPPDATA) {
    $fitnepCandidates += (Join-Path $env:LOCALAPPDATA 'Android/Sdk/platform-tools/adb.exe')
}
$fitnepCandidates += 'D:\Android\Sdk\platform-tools/adb.exe'
$fitnepAdb = $null
foreach ($fitnepCandidate in $fitnepCandidates) {
    if ($fitnepCandidate -and (Test-Path -LiteralPath $fitnepCandidate)) {
        $fitnepAdb = $fitnepCandidate
        break
    }
}
if (-not $fitnepAdb) {
    throw 'ADB not found. Add Android platform-tools to PATH or set ANDROID_HOME.'
}

if (-not $Device) {
    $fitnepReady = @(& $fitnepAdb devices | Select-String "`tdevice$" | ForEach-Object {
        ($_ -split "`t")[0]
    })
    if ($fitnepReady.Count -eq 1) {
        $Device = $fitnepReady[0]
    } elseif ($fitnepReady.Count -eq 0) {
        throw 'No Android device is ready. Connect and unlock the phone, then allow USB debugging.'
    } else {
        throw "Multiple devices are ready. Pass -Device with one of: $($fitnepReady -join ', ')."
    }
}

$fitnepArgs = @('-s', $Device)
foreach ($fitnepPort in $fitnepPorts) {
    & $fitnepAdb @fitnepArgs reverse "tcp:$fitnepPort" "tcp:$fitnepPort"
    if ($LASTEXITCODE -ne 0) {
        throw "Could not forward port $fitnepPort. Reconnect the USB cable and authorize debugging."
    }
}
Write-Output "Forwarded Auth (9099), Firestore (18080) and the local API (3000) to $Device."
& $fitnepAdb @fitnepArgs reverse --list
