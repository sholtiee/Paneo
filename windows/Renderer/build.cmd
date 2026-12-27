@echo off
setlocal
set "OUT=%~1"
set "BUILD=%~dp0..\..\.build\renderer"
cmake -S "%~dp0." -B "%BUILD%" -A x64 || exit /b 1
cmake --build "%BUILD%" --config Release --parallel || exit /b 1
ctest --test-dir "%BUILD%" -C Release --output-on-failure || exit /b 1
cmake --install "%BUILD%" --config Release --prefix "%OUT%" || exit /b 1
