@echo off
cd /d "%~dp0\..\.."
echo Checking LayLoc Companion Bridge dependencies...
python -c "import fastapi, uvicorn, qrcode" >nul 2>&1
if errorlevel 1 (
    echo Installing missing Python dependencies from Tools\LayLocBridge\requirements.txt ...
    python -m pip install -r Tools\LayLocBridge\requirements.txt
)
python -c "import pymobiledevice3" >nul 2>&1
if errorlevel 1 (
    echo [Tip] pymobiledevice3 is not installed yet. Pairing works now, and for live USB location run:
    echo       pip install pymobiledevice3
    echo       (And for iOS 17+/18+, run as Admin: python -m pymobiledevice3 remote tunneld)
) else (
    echo (iOS 17+/18+ users: ensure "python -m pymobiledevice3 remote tunneld" is running as Administrator)
)
echo Starting LayLoc Companion Bridge...
python -m Tools.LayLocBridge.cli serve --host 0.0.0.0 --port 18492
pause
