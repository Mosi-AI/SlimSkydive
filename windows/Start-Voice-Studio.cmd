@echo off
setlocal
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
  echo Set up the Python environment first. See windows\README.md for instructions.
  pause
  exit /b 1
)
".venv\Scripts\python.exe" -B -X utf8 -m openskidive.launcher
if errorlevel 1 pause
endlocal
