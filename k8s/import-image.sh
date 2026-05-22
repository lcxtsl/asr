#!/bin/bash
# ============================================================
# 将 tar.gz 导入为 Docker 镜像并推送到 ACR
#
# 用法：
#   bash k8s/import-image.sh meeting-asr-full.tar.gz
#
# 前提：
#   - 当前机器有 Docker（支持 buildx）
#   - 已登录阿里云 ACR：docker login crpi-xxx.cn-shanghai.personal.cr.aliyuncs.com
# ============================================================

set -e

TAR_FILE="${1:?用法: $0 <tar.gz文件路径>}"
IMAGE_NAME="meeting-asr"
IMAGE_TAG="npu"

# ---- 阿里云 ACR ----
ACR_REGISTRY="crpi-h5ujs5q57e0e72tz.cn-shanghai.personal.cr.aliyuncs.com"
ACR_REPO="dream_acr/meeting-asr"

# ---- 内网 Harbor ----
HARBOR_REGISTRY="172.20.242.100:30500"
HARBOR_REPO="dream_acr/meeting-asr"

echo "=========================================="
echo "1. 导入 tar.gz 为 Docker 镜像"
echo "=========================================="

# 创建临时 Dockerfile
TMPDIR=$(mktemp -d)
cp "$TAR_FILE" "$TMPDIR/rootfs.tar.gz"

cat > "$TMPDIR/Dockerfile" << 'EOF'
FROM scratch
ADD rootfs.tar.gz /

# CANN 环境变量
ENV ASCEND_HOME_PATH=/usr/local/Ascend/ascend-toolkit/latest
ENV ASCEND_OPP_PATH=/usr/local/Ascend/ascend-toolkit/latest/opp
ENV ASCEND_AICPU_PATH=/usr/local/Ascend/ascend-toolkit/latest
ENV LD_LIBRARY_PATH=/usr/local/Ascend/ascend-toolkit/latest/lib64:/usr/local/Ascend/ascend-toolkit/latest/lib64/plugin/opskernel:/usr/local/Ascend/ascend-toolkit/latest/lib64/plugin/nnengine:/usr/local/Ascend/ascend-toolkit/latest/opp/built-in/op_impl/ai_core/tbe/op_tiling/lib/linux/aarch64:/usr/local/Ascend/driver/lib64:/usr/local/Ascend/driver/lib64/common:/usr/local/Ascend/driver/lib64/driver
ENV PYTHONPATH=/usr/local/Ascend/ascend-toolkit/latest/python/site-packages:/usr/local/Ascend/ascend-toolkit/latest/opp/built-in/op_impl/ai_core/tbe
ENV ASR_DEVICE=npu:0
ENV PATH=/usr/local/bin:/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin

WORKDIR /root/meeting-asr
EXPOSE 8000
CMD ["python3", "server.py"]
EOF

echo "构建镜像（ARM64 平台）..."
docker buildx build --platform linux/arm64 \
    --provenance=false --sbom=false \
    -t "${IMAGE_NAME}:${IMAGE_TAG}" \
    --load \
    "$TMPDIR"

rm -rf "$TMPDIR"
echo "镜像构建完成: ${IMAGE_NAME}:${IMAGE_TAG}"

echo ""
echo "=========================================="
echo "2. 推送到阿里云 ACR"
echo "=========================================="
docker tag "${IMAGE_NAME}:${IMAGE_TAG}" "${ACR_REGISTRY}/${ACR_REPO}:${IMAGE_TAG}"
echo "推送中..."
docker push "${ACR_REGISTRY}/${ACR_REPO}:${IMAGE_TAG}"
echo "ACR 推送完成"

echo ""
echo "=========================================="
echo "3. 在 K8s worker 节点拉取并推送到内网 Harbor"
echo "=========================================="
echo "在 K8s worker 节点上执行："
echo ""
echo "  # 从阿里云拉取"
echo "  ctr -n k8s.io image pull ${ACR_REGISTRY}/${ACR_REPO}:${IMAGE_TAG}"
echo ""
echo "  # 打内网 tag"
echo "  ctr -n k8s.io image tag ${ACR_REGISTRY}/${ACR_REPO}:${IMAGE_TAG} ${HARBOR_REGISTRY}/${HARBOR_REPO}:${IMAGE_TAG}"
echo ""
echo "  # 推到内网 Harbor"
echo "  ctr -n k8s.io image push --plain-http ${HARBOR_REGISTRY}/${HARBOR_REPO}:${IMAGE_TAG}"
echo ""
echo "=========================================="
echo "完成！然后 kubectl apply -f k8s/deployment-npu.yaml"
echo "=========================================="
