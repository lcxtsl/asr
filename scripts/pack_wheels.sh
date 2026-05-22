#!/bin/bash
# ============================================================
# 打包 pip 离线 wheel 包
# 在有网的机器上运行，生成 wheels/ 目录
# 同事拿到后用 install.sh 自动离线安装
#
# 注意：wheel 包是平台相关的！
# 需要在目标平台上分别打包，或者指定 --platform 参数
#
# 用法:
#   bash scripts/pack_wheels.sh              # 打包当前平台
#   bash scripts/pack_wheels.sh linux        # 打包 Linux x86_64
#   bash scripts/pack_wheels.sh windows      # 打包 Windows x86_64
# ============================================================
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
WHEELS_DIR="$PROJECT_DIR/wheels"
VENV="$PROJECT_DIR/venv"
PIP="$VENV/bin/pip"

PLATFORM="${1:-current}"

echo "=========================================="
echo "  打包离线 wheel 包 (平台: $PLATFORM)"
echo "=========================================="

mkdir -p "$WHEELS_DIR"

case "$PLATFORM" in
    linux)
        echo "→ 下载 Linux x86_64 wheel 包..."
        "$PIP" download -r "$PROJECT_DIR/requirements.txt" \
            -d "$WHEELS_DIR" \
            --platform manylinux2014_x86_64 \
            --python-version 311 \
            --only-binary=:all:
        "$PIP" download torch torchaudio \
            -d "$WHEELS_DIR" \
            --index-url https://download.pytorch.org/whl/cpu \
            --platform manylinux2014_x86_64 \
            --python-version 311 \
            --only-binary=:all:
        ;;
    windows)
        echo "→ 下载 Windows x86_64 wheel 包..."
        "$PIP" download -r "$PROJECT_DIR/requirements.txt" \
            -d "$WHEELS_DIR" \
            --platform win_amd64 \
            --python-version 311 \
            --only-binary=:all:
        "$PIP" download torch torchaudio \
            -d "$WHEELS_DIR" \
            --index-url https://download.pytorch.org/whl/cpu \
            --platform win_amd64 \
            --python-version 311 \
            --only-binary=:all:
        ;;
    *)
        echo "→ 下载当前平台 wheel 包..."
        "$PIP" download -r "$PROJECT_DIR/requirements.txt" -d "$WHEELS_DIR"
        "$PIP" download torch torchaudio -d "$WHEELS_DIR" \
            --index-url https://download.pytorch.org/whl/cpu
        ;;
esac

echo ""
echo "=========================================="
echo "  打包完成"
echo "=========================================="
echo "目录: $WHEELS_DIR"
echo "文件数: $(ls "$WHEELS_DIR"/*.whl 2>/dev/null | wc -l | tr -d ' ')"
echo "总大小: $(du -sh "$WHEELS_DIR" | cut -f1)"
echo ""
echo "把 wheels/ 目录和项目一起拷给同事即可离线安装"
