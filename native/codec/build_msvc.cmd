@echo off
setlocal
if "%~1"=="" (echo Usage: build_msvc.cmd PATH_TO_FFMPEG_SDK & exit /b 2)
set "SDK_DIR=%~1"
cl /nologo /std:c11 /LD /O2 /W4 /I"%SDK_DIR%\include" "%~dp0kvm_codec.c" /link /LIBPATH:"%SDK_DIR%\lib" avcodec.lib avutil.lib swscale.lib /OUT:"%~dp0..\..\applications\server\lazdesk_codec.dll"
if errorlevel 1 exit /b 1
copy /y "%~dp0..\..\applications\server\lazdesk_codec.dll" "%~dp0..\..\applications\client\lazdesk_codec.dll" >nul
