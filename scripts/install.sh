#!/bin/bash
# ============================================================
# 安装脚本（macOS / Linux / 国产OS）
# 用法: bash install.sh
# ============================================================
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

info() { echo -e "${YELLOW}→ $1${NC}"; }
pass() { echo -e "${GREEN}✓ $1${NC}"; }
fail() { echo -e "${RED}✗ $1${NC}"; exit 1; }

echo ""
echo "=========================================="
echo "  会议 ASR 服务 - 安装"
echo "=========================================="
echo ""

# ---- 检测 Python ----
info "检测 Python..."
PYTHON_CMD=""
for cmd in python3.11 python3.12 python3.10 python3.9 python3; do
    if command -v "$cmd" > /dev/null 2>&1; then
        ver=$("$cmd" --version 2>&1 | grep -oE '[0-9]+\.[0-9]+')
        major=$(echo "$ver" | cut -d. -f1)
        minor=$(echo "$ver" | cut -d. -f2)
        if [ "$major" = "3" ] && [ "$minor" -ge 9 ] && [ "$minor" -le 12 ]; then
            PYTHON_CMD="$cmd"
            break
        fi
    fi
done

if [ -z "$PYTHON_CMD" ]; then
    fail "未找到 Python 3.9~3.12，请先安装"
fi
pass "Python: $($PYTHON_CMD --version)"

# ---- 创建虚拟环境 ----
VENV="$PROJECT_DIR/venv"
if [ -d "$VENV" ] && [ -f "$VENV/bin/python" ]; then
    info "虚拟环境已存在"
else
    info "创建虚拟环境..."
    "$PYTHON_CMD" -m venv "$VENV"
    pass "虚拟环境创建完成"
fi

PIP="$VENV/bin/pip"

# ---- 配置国内 pip 源 ----
"$PIP" config set global.index-url https://mirrors.aliyun.com/pypi/simple/ > /dev/null 2>&1
"$PIP" config set global.trusted-host mirrors.aliyun.com > /dev/null 2>&1

# ---- 检测 GPU ----
HAS_GPU=false
if command -v nvidia-smi > /dev/null 2>&1; then
    if nvidia-smi > /dev/null 2>&1; then
        HAS_GPU=true
        pass "检测到 NVIDIA GPU"
    fi
fi

# ---- 安装 PyTorch ----
info "安装 PyTorch..."
if [ "$HAS_GPU" = true ]; then
    "$PIP" install --upgrade pip > /dev/null
    "$PIP" install torch torchaudio --index-url https://download.pytorch.org/whl/cu121
    pass "PyTorch (CUDA) 安装完成"
else
    "$PIP" install --upgrade pip > /dev/null
    "$PIP" install torch torchaudio --index-url https://download.pytorch.org/whl/cpu
    pass "PyTorch (CPU) 安装完成"
fi

# ---- 安装其他依赖 ----
info "安装其他依赖..."
"$PIP" install -r "$PROJECT_DIR/requirements.txt"
pass "依赖安装完成"

# ---- 检查模型 ----
MODELS_DIR="$PROJECT_DIR/models"
if [ -d "$MODELS_DIR/paraformer-zh" ]; then
    pass "模型文件已就位"
else
    echo -e "${YELLOW}注意：models/ 目录不存在，首次运行需要联网下载模型（约2GB）${NC}"
fi

# ---- 检查 ffmpeg ----
if command -v ffmpeg > /dev/null 2>&1; then
    pass "ffmpeg 已安装"
else
    echo -e "${YELLOW}建议安装 ffmpeg（支持更多音频格式）：${NC}"
    echo "  macOS:  brew install ffmpeg"
    echo "  Ubuntu: sudo apt install ffmpeg"
    echo "  CentOS: sudo yum install ffmpeg"
fi

echo ""
echo "=========================================="
echo -e "  ${GREEN}安装完成！${NC}"
echo "=========================================="
echo ""
echo "使用方法："
echo "  source venv/bin/activate"
echo "  python server.py"
echo "  # 浏览器打开 http://localhost:8000/docs"
echo ""
