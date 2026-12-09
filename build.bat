@echo off
chcp 65001 >nul
cd /d "%~dp0"
set "RIMWORLD=C:\Program Files (x86)\Steam\steamapps\common\RimWorld"

echo Проверяем наличие инструментов сборки...
where dotnet >nul 2>nul
if %errorlevel%==0 goto :dotnet

echo ОШИБКА: Не найден dotnet. Убедись, что установлен .NET SDK.
pause
exit /b 1

:dotnet
echo Начинаем сборку...
dotnet build "Source\RimVisionFree.csproj" -c Release

if not exist "Assemblies\RimVisionFree.dll" (
  echo.
  echo СБОРКА НЕ УДАЛАСЬ. Проверь текст ошибки выше.
  pause
  exit /b 1
)

echo.
echo === Копирую мод в папку Mods игры ===
xcopy /E /I /Y "%~dp0." "%RIMWORLD%\Mods\RimVisionFree\" >nul
echo Готово! Включи RimVisionFree в игре и нажми F8.
pause