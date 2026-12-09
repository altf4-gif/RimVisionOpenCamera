@echo off
chcp 65001 >nul
set "RVROOT=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t=[IO.File]::ReadAllText('%~f0'); $m='::'+'PS1'+'::'; $i=$t.IndexOf($m); Invoke-Expression $t.Substring($i+$m.Length)"
pause
exit /b
::PS1::
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = $env:RVROOT.TrimEnd('\')

$rim = 'C:\Program Files (x86)\Steam\steamapps\common\RimWorld'
if (-not (Test-Path $rim)) { $rim = Read-Host 'Путь к папке RimWorld' }
$mods = Join-Path $rim 'Mods'
$aboutPath = Join-Path $mods 'RimVision\About\About.xml'
if (-not (Test-Path $aboutPath)) { Write-Host 'ОШИБКА: RimVision не установлен в игре. Сначала install_rimvision.bat'; exit 1 }
[xml]$about = Get-Content -Raw $aboutPath
$ver = $about.SelectSingleNode('//supportedVersions/li').InnerText.Trim()
Write-Host "Версия игры/мода: $ver"
if ($ver -eq '1.7') { $ref = 'main'; $proj = 'RimVision.csproj' }
else { $ref = '941d162faeb369a32f519241b9f222ba3ff1bb2d'; $proj = 'Rim3D.csproj' }

# --- 1) исходники нужной версии в папку батника ---
$src = Join-Path $root 'src'
if (-not (Test-Path $src)) {
    Write-Host 'Качаю исходники версии...'
    $zip = Join-Path $env:TEMP 'rv-src.zip'
    Invoke-WebRequest ('https://codeload.github.com/altf4-gif/RimVision/zip/' + $ref) -OutFile $zip
    $ext = Join-Path $env:TEMP 'rv-src-ext'
    if (Test-Path $ext) { Remove-Item -Recurse -Force $ext }
    Expand-Archive -LiteralPath $zip -DestinationPath $ext -Force
    $inner = Get-ChildItem $ext -Directory | Select-Object -First 1
    Move-Item $inner.FullName $src
    Set-Content -LiteralPath (Join-Path $src 'RimWorldPath.txt') -Value $rim -Encoding UTF8
}
$csproj = Join-Path $src ('Source\RimVision\' + $proj)
$c = Get-Content -Raw $csproj
if ($c -match 'net472' -and $c -notmatch 'NETFramework.ReferenceAssemblies') {
    $ins = "  <ItemGroup>`r`n    <PackageReference Include=`"Microsoft.NETFramework.ReferenceAssemblies`" Version=`"1.0.3`" PrivateAssets=`"all`" />`r`n  </ItemGroup>`r`n</Project>"
    Set-Content -LiteralPath $csproj -Value $c.Replace('</Project>', $ins) -Encoding UTF8
}

# --- 2) сборка DLL ---
$harm = Join-Path $mods ('Harmony\' + $ver + '\Assemblies\0Harmony.dll')
if (-not (Test-Path $harm)) {
    $alt = Get-ChildItem (Join-Path $mods 'Harmony') -Recurse -Filter '0Harmony.dll' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($alt) { $harm = $alt.FullName } else { Write-Host 'ОШИБКА: не найден 0Harmony.dll'; exit 1 }
}
Write-Host 'Собираю DLL...'
& dotnet build $csproj -c Release "-p:GameRoot=$rim" "-p:HarmonyPath=$harm"
if ($LASTEXITCODE -ne 0) { Write-Host 'СБОРКА НЕ УДАЛАСЬ. Пришли текст ошибки.'; exit 1 }
[xml]$px = Get-Content -Raw $csproj
$tfm = $px.SelectSingleNode('//TargetFramework').InnerText.Trim()
$asm = $px.SelectSingleNode('//AssemblyName').InnerText.Trim()
$dll = Join-Path (Split-Path $csproj) ('bin\Release\' + $tfm + '\' + $asm + '.dll')
if (-not (Test-Path $dll)) { Write-Host "ОШИБКА: нет $dll"; exit 1 }

# --- 3) локальная копия мода (без ручных моделей) ---
$pkg = Join-Path $root 'Mod\RimVision'
if (Test-Path $pkg) { Remove-Item -Recurse -Force $pkg }
New-Item -ItemType Directory -Force -Path $pkg | Out-Null
$srcMod = Join-Path $src 'Mods\RimVision'
foreach ($d in Get-ChildItem $srcMod -Directory) {
    if ($d.Name -in @('OptionalContent', 'Assemblies')) { continue }
    Copy-Item -Recurse -Force $d.FullName (Join-Path $pkg $d.Name)
}
$modVer = (Get-Content -LiteralPath (Join-Path $src 'Version.txt') -Raw).Trim()
foreach ($f in @((Join-Path $pkg 'About\About.xml')) + @(Get-ChildItem (Join-Path $pkg 'Languages') -Recurse -Filter 'ModDescription.xml' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })) {
    if (Test-Path $f) { Set-Content -LiteralPath $f -Value (Get-Content -Raw $f).Replace('{RimVisionVersion}', $modVer) -Encoding UTF8 }
}
New-Item -ItemType Directory -Force -Path (Join-Path $pkg 'Assemblies') | Out-Null
Copy-Item -LiteralPath $dll -Destination (Join-Path $pkg ('Assemblies\' + $asm + '.dll')) -Force
Write-Host ('Локальный мод собран: ' + $pkg)

# --- 4) установка в игру (с бэкапом старой версии) ---
if (Get-Process RimWorldWin64 -ErrorAction SilentlyContinue) { Write-Host 'ОШИБКА: закрой RimWorld!'; exit 1 }
$installed = Join-Path $mods 'RimVision'
$backup = Join-Path $root ('backup\prev_' + [DateTime]::Now.ToString('yyyyMMdd_HHmmss'))
if (Test-Path $installed) {
    New-Item -ItemType Directory -Force -Path (Split-Path $backup) | Out-Null
    Move-Item $installed $backup
    Write-Host ('Старая версия сохранена: ' + $backup)
}
Copy-Item -Recurse -Force $pkg $installed
Write-Host 'Мод установлен в игру из твоей локальной копии.'

# --- 5) код горы/тумана для анализа ---
$out = Join-Path $root 'mountain_code.txt'
$sb = New-Object Text.StringBuilder
$runtime = Join-Path $src 'Source\RimVision\Runtime'
foreach ($f in Get-ChildItem $runtime -Recurse -Filter *.cs) {
    $lines = Get-Content -LiteralPath $f.FullName
    $hits = @()
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match 'isThickRoof|IsFogged|DrawSpatialFloor') { $hits += $i } }
    if ($hits.Count -eq 0) { continue }
    [void]$sb.AppendLine('==================================================')
    [void]$sb.AppendLine('FILE: ' + $f.FullName)
    [void]$sb.AppendLine('==================================================')
    $printed = @{}
    foreach ($h in $hits) {
        $from = [Math]::Max(0, $h - 45); $to = [Math]::Min($lines.Count - 1, $h + 45)
        for ($i = $from; $i -le $to; $i++) {
            if ($printed.ContainsKey($i)) { continue }
            $printed[$i] = $true
            [void]$sb.AppendLine(('{0,5}: {1}' -f ($i + 1), $lines[$i]))
        }
        [void]$sb.AppendLine('--------------------------------------------------')
    }
}
Set-Content -LiteralPath $out -Value $sb.ToString() -Encoding UTF8

Write-Host ''
Write-Host '=== ГОТОВО. Всё в папке батника: ==='
Write-Host '  src\               - исходники твоей версии'
Write-Host '  Mod\RimVision\     - твоя собранная копия мода (без ручных моделей)'
Write-Host '  backup\            - предыдущие установленные версии'
Write-Host '  mountain_code.txt  - код горы/тумана: скопируй и пришли мне'