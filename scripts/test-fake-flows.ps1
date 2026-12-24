param([string]$DeviceId)

# Run only the fake suite. Other integration tests include live services.
$previous = $env:ORG_GRADLE_PROJECT_FITNEP_FAKE_TESTS
Push-Location (Join-Path $PSScriptRoot '..')
try {
    $env:ORG_GRADLE_PROJECT_FITNEP_FAKE_TESTS = 'true'
    $arguments = @(
        'test', '--no-uninstall', '--reporter', 'expanded',
        'integration_test/auth_session_test.dart',
        'integration_test/reminder_settings_test.dart',
        'integration_test/weight_flow_test.dart'
    )
    if ($DeviceId) {
        $arguments += @('-d', $DeviceId)
    }
    & flutter @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "FitNep integration tests failed (exit code $LASTEXITCODE)."
    }
} finally {
    $env:ORG_GRADLE_PROJECT_FITNEP_FAKE_TESTS = $previous
    Pop-Location
}
