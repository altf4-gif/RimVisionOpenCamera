@echo off
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t=[IO.File]::ReadAllText('%~f0'); $m='::'+'PS1'+'::'; $i=$t.IndexOf($m); Invoke-Expression $t.Substring($i+$m.Length)"
echo.
if errorlevel 1 ( echo === ОШИБКА. Смотри текст выше. === )
pause
exit /b
::PS1::
$ErrorActionPreference = 'Stop'
$root = Join-Path ([Environment]::GetFolderPath('Desktop')) 'RimVisionOpenCamera'
$csproj = Join-Path $root 'src\Source\RimVision\Rim3D.csproj'
if (-not (Test-Path $csproj)) { throw "Не найден репозиторий: $root" }
Set-Location $root
$rt = Join-Path $root 'src\Source\RimVision\Runtime'
Write-Host '=== RimVision OpenCamera #4: плоские спрайты + блок FPV ==='
if (Get-Process -Name 'RimWorldWin64' -ErrorAction SilentlyContinue) { throw 'Закрой RimWorld.' }
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw 'Не найден dotnet (.NET SDK).' }

# ---------- A. Глушим ВСЕ фабрики моделей в OptionalModels.cs ----------
$f = Join-Path $rt 'Rendering\Models\OptionalModels.cs'
$t = [IO.File]::ReadAllText($f)
if ($t.Contains('OpenCamera flat sprites')) { Write-Host 'A: уже применён.' }
else {
    $pat = '(?m)^([ \t]*)((?:(?:internal|public|private|protected)\s+)?(?:static\s+)?OptionalModelLibrary\.Model\s+[A-Za-z0-9_]+\s*\([^)]*\)\s*\{)'
    $n = [regex]::Matches($t, $pat).Count
    if ($n -eq 0) { throw 'A: не нашёл фабрики моделей - исходник изменился.' }
    $t = [regex]::Replace($t, $pat, ('$1$2' + "`n" + '$1    return null; // OpenCamera flat sprites'))
    [IO.File]::WriteAllText($f, $t)
    Write-Host "A: заглушено фабрик моделей: $n (модели больше не строятся, остаётся плоский спрайт)."
}

# ---------- B. Блок входа в вид от первого лица ----------
$f = Join-Path $rt 'Control\PawnControl.cs'
$t = [IO.File]::ReadAllText($f)
if ($t.Contains('OpenCamera no FPV')) { Write-Host 'B: уже применён.' }
else {
    $pat = '(?m)^([ \t]*)((?:(?:internal|public|private)\s+)?static\s+bool\s+Eligible\s*\([^)]*\)\s*\{)'
    if ([regex]::Matches($t, $pat).Count -ge 1) {
        $t = [regex]::Replace($t, $pat, ('$1$2' + "`n" + '$1    return false; // OpenCamera no FPV'))
        [IO.File]::WriteAllText($f, $t)
        Write-Host 'B: PawnControl.Eligible = false - прямое управление/FPV заблокированы.'
    } else { Write-Host 'B: ВНИМАНИЕ - Eligible не найдена, FPV добью следующим батником по дампу.' }
}

# ---------- C. Дамп точных мест для добивания (камни-код + переключатель вида) ----------
$sb = New-Object System.Text.StringBuilder
function Dump([string]$rel, [string]$pattern, [int]$ctx) {
    $p = Join-Path $rt $rel
    if (-not (Test-Path $p)) { return }
    $lines = Get-Content $p
    [void]$sb.AppendLine('==================== ' + $rel + ' ====================')
    $printed = @{}
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match $pattern) {
            $from = [Math]::Max(0, $i - $ctx); $to = [Math]::Min($lines.Count - 1, $i + $ctx)
            for ($j = $from; $j -le $to; $j++) {
                if ($printed.ContainsKey($j)) { continue }
                $printed[$j] = $true
                [void]$sb.AppendLine(('{0,5}: {1}' -f ($j + 1), $lines[$j]))
            }
            [void]$sb.AppendLine('----------------------------------------')
        }
    }
}
Dump 'Core\Rim3DPreview.cs' 'DrawStaticThing' 60
Dump 'Rendering\Models\GeneratedBuildings.cs' 'Chunk|Blocks|Rock|rock|Boulder' 40
Dump 'Rendering\Models\VisualVolumes.cs' 'Chunk|Blocks|Rock|rock|Boulder' 40
Dump 'Control\ViewInput.cs' 'FirstPerson|KeyCode\.V|ToggleView' 40
Dump 'Control\ViewBindings.cs' 'FirstPerson|KeyCode\.V|ToggleView' 40
$out = Join-Path $root 'flat_dump.txt'
Set-Content -LiteralPath $out -Value $sb.ToString() -Encoding UTF8
Write-Host "C: дамп для следующего патча: $out"

# ---------- D. Игра + Harmony + сборка + установка ----------
$game = 'C:\Program Files (x86)\Steam\steamapps\common\RimWorld'
$pathFile = Join-Path $root 'src\RimWorldPath.txt'
if (Test-Path $pathFile) { $l = (Get-Content $pathFile | Select-Object -First 1).Trim(); if ($l) { $game = $l } }
$game = $game.TrimEnd('\')
if (-not (Test-Path (Join-Path $game 'RimWorldWin64_Data\Managed\Assembly-CSharp.dll'))) { throw "RimWorld не найден: $game" }
$candidates = @()
if (Test-Path (Join-Path $game 'Mods')) { $candidates += Get-ChildItem (Join-Path $game 'Mods') -Recurse -Filter 0Harmony.dll -ErrorAction SilentlyContinue }
$ws = Join-Path (Split-Path (Split-Path $game -Parent) -Parent) 'workshop\content\294100\2009463077'
if (Test-Path $ws) { $candidates += Get-ChildItem $ws -Recurse -Filter 0Harmony.dll -ErrorAction SilentlyContinue }
if ($candidates.Count -eq 0) { throw 'Не найден 0Harmony.dll (Workshop id 2009463077).' }
$pref = @($candidates | Where-Object { $_.FullName -match '\\Current\\' })
$harmony = (( $(if ($pref.Count) { $pref } else { $candidates }) ) | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
$t0 = Get-Date
& dotnet build $csproj -c Release -v:m "-p:GameRoot=$game" "-p:HarmonyPath=$harmony"
if ($LASTEXITCODE -ne 0) { throw 'Компиляция не удалась - пришли текст ошибки, поправлю патч.' }
$fresh = Get-ChildItem (Join-Path $root 'src') -Recurse -Filter 'Recovery.Rim3D.dll' -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $t0.AddSeconds(-10) } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $fresh) { throw 'Свежая DLL не найдена.' }
Copy-Item $fresh.FullName (Join-Path $root 'RimVision\Assemblies\Recovery.Rim3D.dll') -Force
$dst = Join-Path $game 'Mods\RimVision'
& robocopy (Join-Path $root 'RimVision') $dst /E /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Ошибка установки: $LASTEXITCODE" }
Write-Host ''
Write-Host '=== ГОТОВО === Мод обновлён.'
Write-Host 'Проверь в игре: камни/мебель плоские, V/вход в FPV не работает.'
Write-Host 'Если камни ВСЁ ЕЩЁ объёмные - пришли flat_dump.txt, следующим батником вырежу их код точно.'