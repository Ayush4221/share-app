# Builds the Android app. Java cannot open its internal socket in this account's temp folder,
# so it is given another one for this build only.
$root = Resolve-Path "$PSScriptRoot\.."
New-Item -ItemType Directory -Force "$root\build\tmp" | Out-Null
$env:JAVA_TOOL_OPTIONS = '-Djdk.net.unixdomain.tmpdir=' + ("$root\build\tmp" -replace '\\', '/')
Set-Location $root
& E:\dev-tools\flutter\bin\flutter.bat build apk --release --target-platform android-arm64,android-arm
exit $LASTEXITCODE
