$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host "=== [1/5] Environment & Tool Check ==="
git --version
python --version
python -m pytest --version

Write-Host "=== [2/5] Regenerate Xcode Project ==="
python Build/generate_xcodeproj.py

Write-Host "=== [3/5] Run Static Project Audit ==="
New-Item -ItemType Directory -Force -Path "release\reports" | Out-Null
python Tools/LayLocAudit/audit_project.py | Out-File -FilePath "release\reports\audit_report.json" -Encoding utf8
if ($LASTEXITCODE -ne 0) {
    throw "Static audit failed!"
}

Write-Host "=== [4/5] Run Windows Verification Suite (pytest) ==="
python -m pytest -v Tests/WindowsVerification | Tee-Object -FilePath "release\reports\pytest_report.txt"
if ($LASTEXITCODE -ne 0) {
    throw "Pytest verification failed!"
}

Write-Host "=== [5/5] Generate Design Previews & Release Bundle ==="
python Build/generate_ui_previews.py
python Build/package_release.py

Write-Host "Windows verification and release packaging completed cleanly."
