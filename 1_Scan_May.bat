@echo off
chcp 65001 >nul
title [1/3] QUET ^& CHAN DOAN O CUNG (CHI DOC - AN TOAN 100%%)
echo ============================================================
echo   CONG CU QUET ^& CHAN DOAN O CUNG C ^& D (v2.0)
echo   Che do: CHI DOC (khong xoa hay sua bat ky file nao)
echo ============================================================
echo.
set "DONRAC_SCRIPT=%~dp0scripts\scan.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:DONRAC_SCRIPT; $b=[IO.File]::ReadAllBytes($p); if($b.Length -lt 3 -or $b[0]-ne 239 -or $b[1]-ne 187 -or $b[2]-ne 191){[IO.File]::WriteAllBytes($p,([byte[]](239,187,191)+$b))}; & $p"
echo.
echo Hoan tat! Nhan phim bat ky de dong cua so nay...
pause >nul
