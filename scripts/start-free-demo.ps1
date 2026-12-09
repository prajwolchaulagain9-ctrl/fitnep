# Run from the repository root. No cloud deployment or billing setup is used.
param([switch]$Reset)

$fitnepPorts = 9099, 18080, 3000
$fitnepActivePorts = @(
    [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() |
        Where-Object { $_.Port -in $fitnepPorts } |
        Select-Object -ExpandProperty Port -Unique
)
if ($fitnepActivePorts.Count -gt 0) {
    throw "Demo port(s) already in use: $($fitnepActivePorts -join ', '). Reuse the running demo or identify the owning service before restarting. No process was stopped."
}

$fitnepPreviousPath = $env:PATH
$fitnepPreviousJavaOptions = $env:JAVA_TOOL_OPTIONS
try {
    if (Test-Path -LiteralPath 'D:\studio\jbr\bin\java.exe') {
        $env:PATH = 'D:\studio\jbr\bin;' + $env:PATH
    } elseif (Test-Path -LiteralPath "$env:ProgramFiles\Android\Android Studio\jbr\bin\java.exe") {
        $env:PATH = "$env:ProgramFiles\Android\Android Studio\jbr\bin;" + $env:PATH
    }
    $env:JAVA_TOOL_OPTIONS = '-Xmx384m -XX:ActiveProcessorCount=2'
    $fitnepDemoArgs = @('emulators:exec', '--only', 'auth,firestore', '--project', 'demo-fitnep', '--non-interactive')
    if (-not $Reset -and (Test-Path -LiteralPath '.dart_tool/free-demo-data/firebase-export-metadata.json')) {
        $fitnepDemoArgs += '--import=.dart_tool/free-demo-data'
    }
    $fitnepDemoArgs += '--export-on-exit=.dart_tool/free-demo-data'
    $fitnepDemoArgs += 'npm --prefix functions run demo:serve'
    & firebase @fitnepDemoArgs
    if ($LASTEXITCODE -ne 0) {
        throw "The local FitNEP demo exited with code $LASTEXITCODE. See the Firebase output above."
    }
} finally {
    $env:PATH = $fitnepPreviousPath
    $env:JAVA_TOOL_OPTIONS = $fitnepPreviousJavaOptions
}
