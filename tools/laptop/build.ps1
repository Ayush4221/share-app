# Compiles the phone's server for this computer, using the Kotlin compiler inside Android Studio.
$ErrorActionPreference = 'Stop'
$root = Resolve-Path "$PSScriptRoot\..\.."
$studio = 'C:\Program Files\Android\Android Studio'
$out = "$root\build\laptop"
New-Item -ItemType Directory -Force $out | Out-Null
$sources = @(Get-ChildItem "$root\android\app\src\main\kotlin\dev\hotspotdrop\core\*.kt" | ForEach-Object FullName) + "$PSScriptRoot\Laptop.kt"
& "$studio\jbr\bin\java.exe" -cp "$studio\plugins\Kotlin\kotlinc\lib\kotlin-compiler.jar" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler `
    -kotlin-home "$studio\plugins\Kotlin\kotlinc" -jvm-target 17 -include-runtime -d "$out\drop.jar" $sources
if ($LASTEXITCODE) { throw 'Compile failed' }
Write-Output "Built $out\drop.jar"
