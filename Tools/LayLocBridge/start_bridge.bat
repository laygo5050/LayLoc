@echo off
cd /d "%~dp0\..\.."
echo Starting LayLoc Companion Bridge...
echo (iOS 17+ users: ensure "pymobiledevice3 remote tunneld" is running as Administrator)
python -m Tools.LayLocBridge.cli serve --host 0.0.0.0 --port 18492
pause
