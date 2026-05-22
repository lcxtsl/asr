#!/bin/bash
# ============================================================
# 构建 Docker 镜像
#
# 用法：
#   bash scripts/build_docker.sh cpu       # 构建 CPU 版
#   bash scripts/build_docker.sh gpu       # 构建 GPU 版
#   bash scripts/build_docker.sh all       # 全部构建
#
# 构建完成后可以导出给同事：
#   docker save meeting-asr:cpu | gzip > meeting-asr-cpu.tar.gz
#   docker save meeting-asr:gpu | gzip > meeting-asr-gpu.tar.gz
#
# 同事加载镜像：
#   docker load < meeting-asr-cpu.tar.gz
# ============================================================
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
IMAGE_NAME="meeting-asr"

build_cpu() {
    echo "=========================================="
    echo "  构建 CPU 镜像: ${IMAGE_NAME}:cpu"
    echo "=========================================="
    docker build -t "${IMAGE_NAME}:cpu" -f docker/Dockerfile.cpu "$PROJECT_DIR"
    echo ""
    echo "✓ 构建完成: ${IMAGE_NAME}:cpu"
    echo "  运行: docker run -p 8000:8000 ${IMAGE_NAME}:cpu"
}

build_gpu() {
    echo "=========================================="
    echo "  构建 GPU 镜像: ${IMAGE_NAME}:gpu"
    echo "=========================================="
    docker build -t "${IMAGE_NAME}:gpu" -f docker/Dockerfile.gpu "$PROJECT_DIR"
    echo ""
    echo "✓ 构建完成: ${IMAGE_NAME}:gpu"
    echo "  运行: docker run --gpus all -p 8000:8000 ${IMAGE_NAME}:gpu"
}

case "${1:-all}" in
    cpu)  build_cpu ;;
    gpu)  build_gpu ;;
    all)  build_cpu; echo ""; build_gpu ;;
    *)
        echo "用法: $0 [cpu|gpu|all]"
        exit 1
        ;;
esac

echo ""
echo "=========================================="
echo "  导出镜像给同事（可选）"
echo "=========================================="
echo "  docker save ${IMAGE_NAME}:cpu | gzip > meeting-asr-cpu.tar.gz"
echo "  docker save ${IMAGE_NAME}:gpu | gzip > meeting-asr-gpu.tar.gz"
echo ""
echo "  同事加载："
echo "  docker load < meeting-asr-cpu.tar.gz"
echo "  docker run -p 8000:8000 ${IMAGE_NAME}:cpu"
