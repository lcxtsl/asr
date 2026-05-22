#!/bin/bash
# ============================================================
# 离线测试脚本
# 用法: bash scripts/test_offline.sh
#
# 测试步骤：
#   1. 检查模型文件是否就位
#   2. 检查 Python 依赖是否已安装
#   3. 用命令行工具识别测试音频
#   4. 启动 API 服务并测试接口
# ============================================================
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
VENV="$PROJECT_DIR/venv"
PYTHON="$VENV/bin/python"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

pass() { echo -e "${GREEN}✓ $1${NC}"; }
fail() { echo -e "${RED}✗ $1${NC}"; exit 1; }
info() { echo -e "${YELLOW}→ $1${NC}"; }

echo ""
echo "=========================================="
echo "  ASR 离线测试"
echo "=========================================="
echo ""

# ---- 1. 检查模型 ----
info "检查模型文件..."
MODELS_DIR="$PROJECT_DIR/models"
for m in paraformer-zh fsmn-vad ct-punc cam++; do
    if [ -d "$MODELS_DIR/$m" ]; then
        size=$(du -sh "$MODELS_DIR/$m" | cut -f1)
        pass "$m ($size)"
    else
        fail "$m 不存在！请先运行: bash scripts/pack_models.sh"
    fi
done
echo ""

# ---- 2. 检查 Python 环境 ----
info "检查 Python 环境..."
if [ ! -f "$PYTHON" ]; then
    fail "虚拟环境不存在: $VENV"
fi
PYVER=$("$PYTHON" --version 2>&1)
pass "Python: $PYVER"

"$PYTHON" -c "import funasr; print(f'  funasr {funasr.__version__}')" 2>/dev/null || fail "funasr 未安装"
"$PYTHON" -c "import torch; print(f'  torch {torch.__version__}')" 2>/dev/null || fail "torch 未安装"
"$PYTHON" -c "import fastapi; print(f'  fastapi {fastapi.__version__}')" 2>/dev/null || fail "fastapi 未安装"
pass "依赖检查通过"
echo ""

# ---- 3. 命令行识别测试 ----
info "命令行识别测试..."
TEST_AUDIO="$PROJECT_DIR/audio/20260404-1346.m4a"
if [ ! -f "$TEST_AUDIO" ]; then
    fail "测试音频不存在: $TEST_AUDIO"
fi

RESULT=$("$PYTHON" "$PROJECT_DIR/transcribe.py" "$TEST_AUDIO" 2>&1)
if echo "$RESULT" | grep -q "说话人:"; then
    SPEAKERS=$(echo "$RESULT" | grep "说话人:" | head -1)
    pass "命令行识别成功 - $SPEAKERS"
else
    echo "$RESULT"
    fail "命令行识别失败"
fi
echo ""

# ---- 4. API 服务测试 ----
info "启动 API 服务..."
"$PYTHON" "$PROJECT_DIR/server.py" &
SERVER_PID=$!

# 等待服务启动
for i in $(seq 1 60); do
    if curl -s http://localhost:8000/health > /dev/null 2>&1; then
        break
    fi
    sleep 1
done

HEALTH=$(curl -s http://localhost:8000/health 2>/dev/null)
if echo "$HEALTH" | grep -q '"model_loaded":true'; then
    pass "API 服务启动成功"
else
    kill $SERVER_PID 2>/dev/null
    fail "API 服务启动失败"
fi

info "测试 /transcribe 接口..."
API_RESULT=$(curl -s -X POST http://localhost:8000/transcribe \
    -F "file=@$TEST_AUDIO" 2>/dev/null)

if echo "$API_RESULT" | grep -q '"code":0'; then
    SEGMENTS=$(echo "$API_RESULT" | "$PYTHON" -c "import json,sys; d=json.load(sys.stdin); print(f'分段:{len(d[\"data\"][\"segments\"])} 说话人:{len(set(s[\"speaker\"] for s in d[\"data\"][\"segments\"]))}')" 2>/dev/null)
    pass "API 识别成功 - $SEGMENTS"
else
    echo "$API_RESULT"
    fail "API 识别失败"
fi

# 停止服务
kill $SERVER_PID 2>/dev/null
wait $SERVER_PID 2>/dev/null
pass "API 服务已停止"

echo ""
echo "=========================================="
echo -e "  ${GREEN}全部测试通过！离线模式正常工作${NC}"
echo "=========================================="
echo ""
