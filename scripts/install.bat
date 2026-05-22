@echo off
REM ============================================================
REM 安装脚本 - Windows 版本
REM
REM 前提条件：
REM   - Python 3.9 ~ 3.12（推荐 3.11）
REM   - pip 已安装
REM
REM 用法：双击运行，或在命令行执行 scripts\install.bat
REM ============================================================

echo.
echo ==========================================
echo   会议 ASR 服务 - Windows 安装
echo ==========================================
echo.

REM 获取项目目录
set "SCRIPT_DIR=%~dp0"
set "PROJECT_DIR=%SCRIPT_DIR%.."

REM 检测 Python
where python >nul 2>&1
if %errorlevel% neq 0 (
    echo [错误] 未找到 Python，请先安装 Python 3.9~3.12
    echo 下载地址: https://www.python.org/downloads/
    pause
    exit /b 1
)

for /f "tokens=*" %%i in ('python --version 2^>^&1') do set PYVER=%%i
echo [OK] %PYVER%

REM 创建虚拟环境
set "VENV=%PROJECT_DIR%\venv"
if exist "%VENV%\Scripts\python.exe" (
    echo [OK] 虚拟环境已存在
) else (
    echo 创建虚拟环境...
    python -m venv "%VENV%"
    echo [OK] 虚拟环境创建完成
)

set "PIP=%VENV%\Scripts\pip.exe"
set "PYTHON=%VENV%\Scripts\python.exe"

REM 安装依赖
set "WHEELS_DIR=%PROJECT_DIR%\wheels"
if exist "%WHEELS_DIR%\*.whl" (
    echo 检测到离线 wheel 包，使用离线安装...
    "%PIP%" install --no-index --find-links="%WHEELS_DIR%" -r "%PROJECT_DIR%\requirements.txt"
) else (
    echo 安装依赖（需要网络）...
    "%PIP%" install --upgrade pip
    "%PIP%" install torch torchaudio --index-url https://download.pytorch.org/whl/cpu
    "%PIP%" install -r "%PROJECT_DIR%\requirements.txt"
)

echo [OK] 依赖安装完成

REM 检查模型
set "MODELS_DIR=%PROJECT_DIR%\models"
if exist "%MODELS_DIR%\paraformer-zh" (
    echo [OK] 模型文件已就位（离线模式）
) else (
    echo.
    echo [注意] models\ 目录不存在，首次运行需要联网下载模型（约2GB）
    echo 如果你有离线模型包，请解压到 %MODELS_DIR%\
)

echo.
echo ==========================================
echo   安装完成！
echo ==========================================
echo.
echo 使用方法：
echo   venv\Scripts\activate
echo.
echo   REM 命令行识别
echo   python transcribe.py audio\20260404-1346.m4a
echo.
echo   REM 启动 API 服务
echo   python server.py
echo   REM 访问 http://localhost:8000/docs
echo.
pause
