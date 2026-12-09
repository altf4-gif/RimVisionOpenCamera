@echo off
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t=[IO.File]::ReadAllText('%~f0'); $m='::'+'PS1'+'::'; $i=$t.IndexOf($m); Invoke-Expression $t.Substring($i+$m.Length)"
pause
exit /b
::PS1::
$ErrorActionPreference = 'Stop'
$src = Join-Path ([Environment]::GetFolderPath('Desktop')) 'RimVision-src\Source\RimVision\Runtime'
if (-not (Test-Path $src)) { Write-Host 'ОШИБКА: нет RimVision-src. Сначала запусти rimvision_build.bat'; exit 1 }
$out = Join-Path ([Environment]::GetFolderPath('Desktop')) 'mountain_code.txt'
$sb = New-Object Text.StringBuilder
foreach ($f in Get-ChildItem $src -Recurse -Filter *.cs) {
    $lines = Get-Content -LiteralPath $f.FullName
    $hits = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match 'isThickRoof|IsFogged|DrawSpatialFloor') { $hits += $i }
    }
    if ($hits.Count -eq 0) { continue }
    [void]$sb.AppendLine('==================================================')
    [void]$sb.AppendLine('FILE: ' + $f.FullName)
    [void]$sb.AppendLine('==================================================')
    $printed = @{}
    foreach ($h in $hits) {
        $from = [Math]::Max(0, $h - 45)
        $to = [Math]::Min($lines.Count - 1, $h + 45)
        for ($i = $from; $i -le $to; $i++) {
            if ($printed.ContainsKey($i)) { continue }
            $printed[$i] = $true
            [void]$sb.AppendLine(('{0,5}: {1}' -f ($i + 1), $lines[$i]))
        }
        [void]$sb.AppendLine('--------------------------------------------------')
    }
}
Set-Content -LiteralPath $out -Value $sb.ToString() -Encoding UTF8
Write-Host ('Готово: ' + $out)
Write-Host 'Открой файл, скопируй всё и пришли в чат.'