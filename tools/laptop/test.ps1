# Runs the receiver on this laptop. Join the iPhone's hotspot first, then open the printed address in Safari.
# Optional: list files to offer to the iPhone, for example  .\test.ps1 C:\photo.jpg
param([Parameter(ValueFromRemainingArguments)][string[]]$Files = @())
$ErrorActionPreference = 'Stop'
$root = Resolve-Path "$PSScriptRoot\..\.."
if (-not (Test-Path "$root\build\laptop\drop.jar")) { & "$PSScriptRoot\build.ps1" }
$token = -join (1..6 | ForEach-Object { 'abcdefghjkmnpqrstuvwxyz23456789'[(Get-Random -Maximum 31)] })
Write-Output 'If Windows asks about network access, allow it for public networks. Press Ctrl+C to stop.'
& 'C:\Program Files\Android\Android Studio\jbr\bin\java.exe' -cp "$root\build\laptop\drop.jar" `
    dev.hotspotdrop.laptop.LaptopKt "$root\android\app\src\main\assets\index.html" "$root\build\laptop\received" $token 8080 $Files
