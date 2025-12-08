@echo off
chcp 65001 > nul
title Backrooms Monitor

powershell -ExecutionPolicy Bypass -File "%~dp0backrooms\watch-backrooms.ps1" -Interval 2

pause
