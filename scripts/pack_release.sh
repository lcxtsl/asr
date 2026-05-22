#!/bin/bash
# ============================================================
# 打包发布包给同事
# 生成 dist/meeting-asr.tar.gz
# ============================================================
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
DIST_DIR="$PROJECT_DIR/dist"
PACK_DIR="$DIST_DIR/meeting-asr"

echo "=========================================="
echo "  打包发布包"
echo "=========================================="

# 清理
rm -rf "$PACK_DIR"
mkdir -p "$PACK_DIR"

# 复制代码
cp "$PROJECT_DIR/config.py" "$PACK_DIR/"
cp "$PROJECT_DIR/server.py" "$PACK_DIR/"
cp "$PROJECT_DIR/transcribe.py" "$PACK_DIR/"
cp "$PROJECT_DIR/requirements.txt" "$PACK_DIR/"
cp "$PROJECT_DIR/docker-compose.yml" "$PACK_DIR/"
cp "$PROJECT_DIR/README.md" "$PACK_DIR/"

# 复制 Docker 文件
mkdir -p "$PACK_DIR/docker"
cp "$PROJECT_DIR/docker/Dockerfile.cpu" "$PACK_DIR/docker/"
cp "$PROJECT_DIR/docker/Dockerfile.gpu" "$PACK_DIR/docker/"

# 复制 .dockerignore
cp "$PROJECT_DIR/.dockerignore" "$PACK_DIR/"

# 复制模型
echo "→ 复制模型文件（约 2.1GB）..."
cp -r "$PROJECT_DIR/models" "$PACK_DIR/models"

# 复制测试音频
mkdir -p "$PACK_DIR/audio"
cp "$PROJECT_DIR/audio/20260404-1346.m4a" "$PACK_DIR/audio/" 2>/dev/null || true

# 打包
echo "→ 压缩中..."
cd "$DIST_DIR"
tar czf meeting-asr.tar.gz meeting-asr/

# 清理临时目录
rm -rf "$PACK_DIR"

SIZE=$(du -sh "$DIST_DIR/meeting-asr.tar.gz" | cut -f1)
echo ""
echo "=========================================="
echo "  打包完成！"
echo "=========================================="
echo "  文件: dist/meeting-asr.tar.gz"
echo "  大小: $SIZE"
echo ""
echo "  同事拿到后："
echo "    tar xzf meeting-asr.tar.gz"
echo "    cd meeting-asr"
echo "    docker compose up asr-cpu"
