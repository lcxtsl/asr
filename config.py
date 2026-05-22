"""
ASR 服务配置
所有配置通过环境变量控制，零硬编码
"""
import os
import platform
import pathlib

# ---- 项目根目录（自动检测） ----
PROJECT_DIR = pathlib.Path(__file__).parent.resolve()

# ---- 模型配置 ----
# 优先级：环境变量 > 本地 models/ 目录 > 在线下载（需联网）
MODELS_DIR = pathlib.Path(os.getenv("MODELS_DIR", str(PROJECT_DIR / "models")))


def _resolve_model(env_key: str, name: str) -> str:
    """解析模型路径：环境变量 > 本地目录 > 在线名称"""
    env_val = os.getenv(env_key)
    if env_val:
        return env_val
    local_path = MODELS_DIR / name
    if local_path.is_dir():
        return str(local_path)
    return name


ASR_MODEL = _resolve_model("ASR_MODEL", "paraformer-zh")
STREAM_ASR_MODEL = _resolve_model("STREAM_ASR_MODEL", "paraformer-zh-streaming")
VAD_MODEL = _resolve_model("VAD_MODEL", "fsmn-vad")
PUNC_MODEL = _resolve_model("PUNC_MODEL", "ct-punc")
SPK_MODEL = _resolve_model("SPK_MODEL", "cam++")


# ---- 设备自动检测 ----
def _detect_device() -> str:
    env_device = os.getenv("ASR_DEVICE")

    try:
        import torch
    except ImportError:
        return env_device if env_device else "cpu"

    # 优先检测 NPU（华为昇腾）
    npu_available = False
    try:
        import torch_npu  # noqa: F401
        npu_available = torch.npu.is_available()
    except ImportError:
        pass
    except Exception:
        # torch_npu 导入成功但 npu.is_available() 可能因驱动问题抛异常
        pass

    # 如果环境变量指定了 npu 但实际不可用，fallback 到 cpu
    if env_device:
        if env_device.startswith("npu") and not npu_available:
            import logging
            logging.warning(
                f"ASR_DEVICE={env_device} 但 NPU 不可用（torch_npu 未安装或驱动异常），"
                f"回退到 CPU。请检查 torch_npu 安装和昇腾驱动。"
            )
            return "cpu"
        if env_device.startswith("cuda") and not torch.cuda.is_available():
            import logging
            logging.warning(
                f"ASR_DEVICE={env_device} 但 CUDA 不可用，回退到 CPU。"
            )
            return "cpu"
        return env_device

    if npu_available:
        return "npu:0"
    if torch.cuda.is_available():
        return "cuda:0"
    return "cpu"


DEVICE = _detect_device()

# ---- 推理参数 ----
BATCH_SIZE_S = int(os.getenv("BATCH_SIZE_S", "300"))
STREAM_CHUNK_SIZE = [
    int(v.strip())
    for v in os.getenv("STREAM_CHUNK_SIZE", "0,10,5").split(",")
]
STREAM_ENCODER_CHUNK_LOOK_BACK = int(os.getenv("STREAM_ENCODER_CHUNK_LOOK_BACK", "4"))
STREAM_DECODER_CHUNK_LOOK_BACK = int(os.getenv("STREAM_DECODER_CHUNK_LOOK_BACK", "1"))

# ---- 服务配置 ----
HOST = os.getenv("ASR_HOST", "0.0.0.0")
PORT = int(os.getenv("ASR_PORT", "8000"))
MAX_FILE_SIZE = int(os.getenv("MAX_FILE_SIZE", str(500 * 1024 * 1024)))
