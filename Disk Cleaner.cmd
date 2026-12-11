@echo off
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Minimized -File "%~dp0DiskCleaner.ps1"
