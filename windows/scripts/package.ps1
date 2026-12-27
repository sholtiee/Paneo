$ErrorActionPreference = 'Stop'
Set-Location "$PSScriptRoot/../.."
$stage = Join-Path $PWD 'dist/Paneo-win-x64'
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
dotnet build windows/Paneo/Paneo.csproj -c Release -o $stage
if ($LASTEXITCODE) { throw 'WPF build failed' }
$required = @('Paneo.exe', 'Paneo.Core.dll', 'Newtonsoft.Json.dll', 'Paneo.exe.config')
& ./windows/Renderer/build.cmd $stage
if ($LASTEXITCODE) { throw 'Native build failed' }
$required += @('Paneo.Renderer.exe', 'Paneo.Scene.exe', 'Notices/QuickJS-LICENSE.txt', 'Scenes/Agent.en.md', 'Scenes/Agent.ru.md')
Copy-Item LICENSE "$stage/LICENSE.txt"
Copy-Item windows/README.md $stage
Copy-Item WINDOWS-TESTING.md $stage
Copy-Item windows/LICENSE-Newtonsoft.txt $stage
if (Test-Path 'Scenes/Examples') {
    New-Item "$stage/Scenes" -ItemType Directory -Force | Out-Null
    Copy-Item Scenes/Examples "$stage/Scenes/" -Recurse
    Copy-Item Scenes/Template "$stage/Scenes/" -Recurse
    Copy-Item Scenes/Agent.*.md "$stage/Scenes/"
}
$required += @('Scenes/Template/scene.js', 'Scenes/Template/preview.png', 'Scenes/Template/manifest.json')
foreach ($file in $required) {
    $path = Join-Path $stage $file
    if (!(Test-Path $path -PathType Leaf)) { throw "Missing $file" }
    if ($file -like '*.exe') {
        $bin = [IO.File]::ReadAllBytes($path)
        $pe = [BitConverter]::ToInt32($bin, 60)
        if ([BitConverter]::ToUInt32($bin, $pe) -ne 0x4550 -or
            [BitConverter]::ToUInt16($bin, $pe + 4) -ne 0x8664) { throw "Expected x64 PE: $file" }
    }
}
$zip = 'Paneo-0.2.0-Windows-x64.zip'
Compress-Archive -Path "$stage/*" -DestinationPath "dist/$zip" -Force
$hash = (Get-FileHash "dist/$zip" -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $zip" | Set-Content dist/SHA256SUMS.windows -Encoding ascii
