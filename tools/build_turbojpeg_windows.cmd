@echo off
rem TurboJPEG with optional built-in DXGI; no KVM_STANDALONE required.
python "%~dp0build_turbojpeg.py" %*
exit /b %errorlevel%
