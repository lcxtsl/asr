#!/bin/bash
# ============================================================
# 打包模型到项目 models/ 目录
# 运行一次即可，之后完全离线使用
# ============================================================
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
MODELS_DIR="$PROJECT_DIR/models"
CACHE_DIR="$HOME/.cache/modelscope/hub/models/iic"

echo "=========================================="
echo "  打包 ASR 模型到项目目录"
echo "=========================================="

mkdir -p "$MODELS_DIR"

copy_model() {
    local local_name="$1"
    local cache_name="$2"
    local src="$CACHE_DIR/$cache_name"
    local dst="$MODELS_DIR/$local_name"

    if [ -d "$dst" ]; then
        echo "✓ $local_name 已存在，跳过"
        return
    fi

    if [ ! -d "$src" ]; then
        echo "✗ 缓存中未找到 $cache_name"
        echo "  请先联网运行一次: python transcribe.py audio/20260404-1346.m4a"
        exit 1
    fi

    echo "→ 复制 $local_name ..."
    cp -r "$src" "$dst"
    echo "  完成: $(du -sh "$dst" | cut -f1)"
}

copy_model "paraformer-zh" "speech_seaco_paraformer_large_asr_nat-zh-cn-16k-common-vocab8404-pytorch"
copy_model "paraformer-zh-streaming" "speech_paraformer-large_asr_nat-zh-cn-16k-common-vocab8404-online"
copy_model "fsmn-vad" "speech_fsmn_vad_zh-cn-16k-common-pytorch"
copy_model "ct-punc" "punc_ct-transformer_cn-en-common-vocab471067-large"
copy_model "cam++" "speech_campplus_sv_zh-cn_16k-common"

echo ""
echo "=========================================="
echo "  打包完成！models/ 目录内容："
echo "=========================================="
du -sh "$MODELS_DIR"/*
echo ""
echo "总大小: $(du -sh "$MODELS_DIR" | cut -f1)"
echo ""
echo "现在可以断网测试了："
echo "  python transcribe.py audio/20260404-1346.m4a"
