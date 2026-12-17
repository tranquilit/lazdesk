@echo off
rem TurboJPEG-only profile; no KVM_STANDALONE required.
python "%~dp0build_turbojpeg.py" %*
exit /b %errorlevel%
