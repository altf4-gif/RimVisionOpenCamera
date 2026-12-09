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
Write-Host '=== RimVision OpenCamera #3: переводы + StaticConstructorOnStartup ==='
if (Get-Process -Name 'RimWorldWin64' -ErrorAction SilentlyContinue) { throw 'Закрой RimWorld.' }
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw 'Не найден dotnet (.NET SDK).' }

# ---------- 1. Чистка DefInjected по фактическим defName джобов ----------
$defsFile = Join-Path $root 'RimVision\Defs\JobDefs\Recovery_Rim3D.xml'
$valid = @([regex]::Matches([IO.File]::ReadAllText($defsFile), '<defName>([^<]+)</defName>') | ForEach-Object { $_.Groups[1].Value })
Write-Host ("Известные джобы: " + ($valid -join ', '))
$elPat = '(?s)<([A-Za-z0-9_]+)\.[A-Za-z0-9_.]+>.*?</\1\.[A-Za-z0-9_.]+>'
function Repair-DefInjected([string]$path) {
    if (-not (Test-Path $path)) { return 0 }
    $txt = [IO.File]::ReadAllText($path)
    $ms = [regex]::Matches($txt, $elPat)
    if ($ms.Count -eq 0) { return 0 }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append($txt.Substring(0, $ms[0].Index))
    $removed = 0
    foreach ($m in $ms) {
        if ($script:valid -contains $m.Groups[1].Value) { [void]$sb.AppendLine(); [void]$sb.Append('  ' + $m.Value) }
        else { $removed++ }
    }
    $last = $ms[$ms.Count - 1]
    [void]$sb.Append($txt.Substring($last.Index + $last.Length))
    [IO.File]::WriteAllText($path, $sb.ToString())
    return $removed
}
foreach ($base in @((Join-Path $root 'src\Mods\RimVision'), (Join-Path $root 'RimVision'))) {
    foreach ($lang in @('English','Russian')) {
        $p = Join-Path $base "Languages\$lang\DefInjected\JobDef\Rim3D.xml"
        $n = Repair-DefInjected $p
        if ($n -gt 0) { Write-Host "$lang : удалено мёртвых записей: $n ($p)" }
    }
}

# ---------- 2. Атрибут StaticConstructorOnStartup для MapView ----------
$marker = '[StaticConstructorOnStartup]'
$patched = $false
foreach ($rel in @('src\Source\RimVision\Runtime\Core\Rim3DPreview.cs',
                   'src\Source\RimVision\Runtime\Rendering\World\ChunkMeshReuse.cs')) {
    $f = Join-Path $root $rel
    if (-not (Test-Path $f)) { continue }
    $t = [IO.File]::ReadAllText($f)
    if ($t.Contains($marker)) { $patched = $true; break }
    if ($t -match 'class\s+MapView\b') {
        $t2 = [regex]::Replace($t, '(?m)^(\s*)((?:public\s+)?(?:sealed\s+)?partial\s+class\s+MapView\b)', ('$1' + $marker + "`n" + '$1$2'), 1)
        if ($t2 -ne $t) {
            [IO.File]::WriteAllText($f, $t2)
            Write-Host "Атрибут добавлен: $rel"
            $patched = $true; break
        }
    }
}
if (-not $patched) { Write-Host 'ВНИМАНИЕ: не нашёл, куда повесить атрибут MapView - пропустил.' }

# ---------- 3. Игра + Harmony ----------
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

# ---------- 4. Компиляция + установка ----------
$t0 = Get-Date
& dotnet build $csproj -c Release -v:m "-p:GameRoot=$game" "-p:HarmonyPath=$harmony"
if ($LASTEXITCODE -ne 0) { throw 'Компиляция не удалась.' }
$fresh = Get-ChildItem (Join-Path $root 'src') -Recurse -Filter 'Recovery.Rim3D.dll' -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $t0.AddSeconds(-10) } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $fresh) { throw 'Свежая DLL не найдена.' }
Copy-Item $fresh.FullName (Join-Path $root 'RimVision\Assemblies\Recovery.Rim3D.dll') -Force
$dst = Join-Path $game 'Mods\RimVision'
& robocopy (Join-Path $root 'RimVision') $dst /E /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Ошибка установки: $LASTEXITCODE" }
Write-Host ''
Write-Host '=== ГОТОВО === Мод обновлён в Mods\RimVision.'
Write-Host 'Проверь: в новом логе не должно быть "Translation data ... 9 errors" и предупреждения про MapView.'