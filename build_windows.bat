@echo off
chcp 65001 >nul
rem 在有 Flutter + Visual Studio C++ 工具链的 Windows 电脑上，双击即可打包 Windows 版。
cd /d "%~dp0"
call flutter pub get || goto :err
call flutter build windows --release || goto :err
echo.
echo 打包完成：build\windows\x64\runner\Release\zip_squeezer.exe
pause
exit /b 0
:err
echo.
echo 打包失败：请确认已安装 Flutter SDK 和 Visual Studio 的“使用 C++ 的桌面开发”组件。
pause
exit /b 1
