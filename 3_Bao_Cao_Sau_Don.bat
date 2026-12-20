@echo off
chcp 65001 >nul
title [3/3] XUAT PHIEU KET QUA TRUOC / SAU KHI DON
echo ============================================================
echo   XUAT PHIEU KET QUA SO SANH TRUOC / SAU (v2.0)
echo ============================================================
echo.
set "DONRAC_SCRIPT=%~dp0scripts\after_report.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:DONRAC_SCRIPT; $b=[IO.File]::ReadAllBytes($p); if($b.Length -lt 3 -or $b[0]-ne 239 -or $b[1]-ne 187 -or $b[2]-ne 191){[IO.File]::WriteAllBytes($p,([byte[]](239,187,191)+$b))}; & $p"
echo.
echo Hoan tat! Nhan phim bat ky de dong cua so nay...
pause >nul
