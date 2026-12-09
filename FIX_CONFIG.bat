@echo off
chcp 65001 >nul
setlocal
set "RVOC_ROOT=%~dp0"
set "RVOC_PS=%TEMP%\rvoc_cfg_%RANDOM%%RANDOM%.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$l=[IO.File]::ReadAllLines('%~f0',[Text.Encoding]::UTF8); $i=[Array]::IndexOf($l,'#__PS_BEGIN__'); if($i -lt 0 -or $i -ge $l.Count-1){ exit 1 }; [IO.File]::WriteAllLines('%RVOC_PS%',$l[($i+1)..($l.Count-1)],(New-Object Text.UTF8Encoding($true)))"
if not exist "%RVOC_PS%" ( echo [ERROR] extraction failed & pause & exit /b 1 )
powershell -NoProfile -ExecutionPolicy Bypass -File "%RVOC_PS%"
set "RVOC_ERR=%ERRORLEVEL%"
del "%RVOC_PS%" >nul 2>nul
pause
exit /b %RVOC_ERR%
#__PS_BEGIN__
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = ($env:RVOC_ROOT).TrimEnd('\')

$game = 'C:\Program Files (x86)\Steam\steamapps\common\RimWorld'
foreach ($pf in @((Join-Path $root 'RimWorldPath.txt'), (Join-Path $root 'src\RimWorldPath.txt'))) {
    if (Test-Path $pf) {
        $l = (Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Where-Object { $_.Trim() } | Select-Object -First 1)
        if ($l) { $game = $l.Trim() }
        break
    }
}
$game = $game.TrimEnd('\')
if (Get-Process -Name 'RimWorldWin64' -ErrorAction SilentlyContinue) { throw 'Закрой RimWorld.' }

# --- патч действительно лежит в игре? ---
$patchDll = Join-Path $game 'Mods\RimVisionOpenCamera\Assemblies\RimVisionOpenCamera.dll'
if (-not (Test-Path $patchDll)) { throw "Нет $patchDll — сначала запусти OpenCamera.bat (должно быть «Мод-патч установлен»)." }
Write-Host "Патч на месте: $patchDll"

# --- чиним ModsConfig.xml (1.6 = activeMods) ---
$cfgPath = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'AppData\LocalLow\Ludeon Studios\RimWorld by Ludeon Studios\Config\ModsConfig.xml'
if (-not (Test-Path $cfgPath)) { throw 'ModsConfig.xml не найден — запусти игру один раз и повтори.' }
Copy-Item $cfgPath "$cfgPath.bak_rvoc2" -Force
[xml]$cfg = Get-Content -LiteralPath $cfgPath -Encoding UTF8
$mc = $cfg.ModsConfigData
if (-not $mc) { throw 'ModsConfig.xml повреждён.' }

$bad = $mc.SelectSingleNode('activePackageIds')
if ($bad) { [void]$mc.RemoveChild($bad); Write-Host 'Удалил мусорный узел activePackageIds.' -ForegroundColor Yellow }

$node = $mc.SelectSingleNode('activeMods')
if (-not $node) { $node = $cfg.CreateElement('activeMods'); [void]$mc.AppendChild($node) }
$ids = @(); foreach ($n in $node.SelectNodes('li')) { $ids += $n.InnerText }

if (-not (@($ids | Where-Object { $_ -ieq 'brrainz.harmony' }).Count)) { $ids = @('brrainz.harmony') + $ids }
if (-not (@($ids | Where-Object { $_ -ieq 'papaya.rimvision' }).Count)) { $ids += 'papaya.rimvision' }

$ids = @($ids | Where-Object { $_ -ine 'altf4.rimvision.opencamera' })
$idx = -1
for ($i = 0; $i -lt $ids.Count; $i++) { if ($ids[$i] -ieq 'papaya.rimvision') { $idx = $i } }
if ($idx -ge 0) {
    $new = @($ids[0..$idx])
    $new += 'altf4.rimvision.opencamera'
    if ($idx + 1 -lt $ids.Count) { $new += @($ids[($idx + 1)..($ids.Count - 1)]) }
    $ids = $new
} else {
    $ids += 'altf4.rimvision.opencamera'
}

$node.RemoveAll()
foreach ($id in $ids) { $e = $cfg.CreateElement('li'); $e.InnerText = $id; [void]$node.AppendChild($e) }
$cfg.Save($cfgPath)
Write-Host ('ModsConfig.xml исправлен: патч включён после papaya.rimvision (бэкап: ModsConfig.xml.bak_rvoc2).') -ForegroundColor Green

# --- правим OpenCamera.bat под 1.6 на будущее ---
$bat = Join-Path $root 'OpenCamera.bat'
if (Test-Path $bat) {
    $c = [IO.File]::ReadAllText($bat, [Text.Encoding]::UTF8)
    if ($c.Contains("SelectSingleNode('activeMods')")) {
        Write-Host 'OpenCamera.bat уже под формат 1.6.'
    }
    elseif ($c.Contains("SelectSingleNode('activePackageIds')")) {
        $c = $c.Replace("SelectSingleNode('activePackageIds')", "SelectSingleNode('activeMods'); if (-not `$node) { `$node = `$mc.SelectSingleNode('activePackageIds') }")
        $c = $c.Replace("CreateElement('activePackageIds')", "CreateElement('activeMods')")
        [IO.File]::WriteAllText($bat, $c, (New-Object Text.UTF8Encoding($false)))
        Write-Host 'OpenCamera.bat пропатчен: теперь пишет в activeMods.' -ForegroundColor Green
    }
    else {
        Write-Host 'Не нашёл в OpenCamera.bat блок включения модов — он не будет правиться (на текущую установку это не влияет).' -ForegroundColor Yellow
    }
}

Write-Host ''
Write-Host '=== ГОТОВО ===' -ForegroundColor Cyan
Write-Host 'Запускай игру. Жми O (или F8) — сразу свободный полёт, без первого лица; всё 2D-спрайтами.'
Write-Host 'Если патч снова не работает — пришли Player.log, ищи строки [RimVisionOpenCamera].'