@echo off
chcp 65001 >nul
title dephell
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0dephell.ps1" -Watch %*
