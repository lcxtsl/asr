"""
会议 ASR 服务 - 基于 FunASR
支持语音识别 + 说话人分离，一个文件搞定
"""
import asyncio
import json
import logging
import math
import threading
import os
import uuid
import tempfile
from concurrent.futures import ThreadPoolExecutor
from contextlib import asynccontextmanager
from typing import Optional

import numpy as np
from fastapi import FastAPI, File, Form, UploadFile, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware

# NPU 支持：必须在 import funasr 之前加载 torch_npu，注册 npu device
try:
    import torch_npu  # noqa: F401
except ImportError:
    pass

from funasr import AutoModel

import config

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")
logger = logging.getLogger(__name__)

# ---- 全局模型实例 ----
model = None
streaming_model = None
streaming_model_lock = threading.Lock()
executor = ThreadPoolExecutor(max_workers=2)


def load_model():
    """加载 FunASR 模型"""
    global model
    logger.info("正在加载模型（首次需下载，请耐心等待）...")
    logger.info(f"  ASR: {config.ASR_MODEL}")
    logger.info(f"  VAD: {config.VAD_MODEL}")
    logger.info(f"  标点: {config.PUNC_MODEL}")
    logger.info(f"  说话人: {config.SPK_MODEL}")
    logger.info(f"  设备: {config.DEVICE}")

    model = AutoModel(
        model=config.ASR_MODEL,
        vad_model=config.VAD_MODEL,
        punc_model=config.PUNC_MODEL,
        spk_model=config.SPK_MODEL,
        device=config.DEVICE,
        disable_update=True,  # 离线模式，不检查更新
    )
    logger.info("模型加载完成，服务就绪")


def load_streaming_model():
    """懒加载专用流式 ASR 模型。"""
    global streaming_model
    if streaming_model is not None:
        return streaming_model

    with streaming_model_lock:
        if streaming_model is None:
            logger.info("正在加载流式 ASR 模型...")
            logger.info(f"  Stream ASR: {config.STREAM_ASR_MODEL}")
            logger.info(f"  设备: {config.DEVICE}")
            streaming_model = AutoModel(
                model=config.STREAM_ASR_MODEL,
                device=config.DEVICE,
                disable_update=True,
            )
            logger.info("流式 ASR 模型加载完成")
    return streaming_model


def do_transcribe(audio_path: str, num_speakers: Optional[int] = None) -> dict:
    """执行识别（同步，在线程池中调用）"""
    kwargs = {"input": audio_path, "batch_size_s": config.BATCH_SIZE_S}
    if num_speakers and num_speakers > 0:
        kwargs["spk_kwargs"] = {"num_speakers": num_speakers}

    results = model.generate(**kwargs)

    if not results:
        #return {"text": "", "duration": 0.0, "segments": []}
        return []

    segments = []
    full_text_parts = []

    for r in results:
        text = r.get("text", "")
        full_text_parts.append(text)

        for s in r.get("sentence_info", []):
            segments.append({
                #"speaker": f"speaker_{s.get('spk', 0)}",
                "speaker": str(s.get("spk", 0)),
                "start_time": round(s.get("start", 0) / 1000, 2),
                "end_time": round(s.get("end", 0) / 1000, 2),
                "text": s.get("text", ""),
            })
            
    # ---- 合并连续相同 speaker ----
    merged = []
    for seg in segments:
        if not merged:
            # 初始化 is_leader 字段
            if "is_leader" not in seg:
                seg["is_leader"] = False
            merged.append(seg)
            continue
        last = merged[-1]
        if seg["speaker"] == last["speaker"]:
            last["text"] += seg["text"]
            last["end_time"] = seg["end_time"]
            # 使用 get() 防止 KeyError
            last["is_leader"] = last.get("is_leader", False) or seg.get("is_leader", False)
        else:
            if "is_leader" not in seg:
                seg["is_leader"] = False
            merged.append(seg)
                
    segments = merged

    duration = max((seg["end_time"] for seg in segments), default=0.0)
    #return {"text": "".join(full_text_parts), "duration": duration, "segments": segments}
    return segments


def pcm_s16le_to_float32(audio_bytes: bytes) -> np.ndarray:
    if len(audio_bytes) % 2 != 0:
        raise ValueError("pcm_s16le 音频字节长度必须是 2 的倍数")
    return np.frombuffer(audio_bytes, dtype="<i2").astype("float32") / 32768.0


def do_streaming_transcribe(
    speech_chunk: np.ndarray,
    cache: dict,
    is_final: bool,
    chunk_size: list[int],
    encoder_chunk_look_back: int,
    decoder_chunk_look_back: int,
) -> str:
    current_model = load_streaming_model()
    results = current_model.generate(
        input=speech_chunk,
        cache=cache,
        is_final=is_final,
        chunk_size=chunk_size,
        encoder_chunk_look_back=encoder_chunk_look_back,
        decoder_chunk_look_back=decoder_chunk_look_back,
    )
    if not results:
        return ""
    return results[0].get("text", "")


def _embedding_to_list(embedding) -> list[float]:
    """Convert FunASR/Torch embedding output into a plain JSON-friendly vector."""
    if hasattr(embedding, "detach"):
        embedding = embedding.detach().cpu().reshape(-1).tolist()
    elif hasattr(embedding, "reshape"):
        embedding = embedding.reshape(-1).tolist()

    return [float(v) for v in embedding]


def extract_voiceprint(audio_path: str) -> list[float]:
    """Extract a stateless speaker embedding from an audio file."""
    if model is None or model.spk_model is None:
        raise RuntimeError("声纹模型尚未加载")

    spk_kwargs = dict(model.spk_kwargs)
    spk_kwargs["device"] = config.DEVICE
    results = model.inference(audio_path, model=model.spk_model, kwargs=spk_kwargs)
    if not results or "spk_embedding" not in results[0]:
        raise RuntimeError("未能提取声纹")

    return _embedding_to_list(results[0]["spk_embedding"])


def parse_embedding(raw_embedding: str) -> list[float]:
    """Parse an embedding supplied by the caller as JSON."""
    try:
        value = json.loads(raw_embedding)
    except json.JSONDecodeError as exc:
        raise ValueError("embedding 必须是 JSON 数组") from exc

    if isinstance(value, dict):
        value = value.get("embedding")
    if isinstance(value, list) and len(value) == 1 and isinstance(value[0], list):
        value = value[0]
    if not isinstance(value, list):
        raise ValueError("embedding 必须是数值数组，或包含 embedding 字段的对象")

    try:
        return [float(v) for v in value]
    except (TypeError, ValueError) as exc:
        raise ValueError("embedding 中只能包含数值") from exc


def cosine_similarity(embedding_a: list[float], embedding_b: list[float]) -> float:
    if len(embedding_a) != len(embedding_b):
        raise ValueError("两个 embedding 维度不一致")
    if not embedding_a:
        raise ValueError("embedding 不能为空")

    dot = sum(a * b for a, b in zip(embedding_a, embedding_b))
    norm_a = math.sqrt(sum(a * a for a in embedding_a))
    norm_b = math.sqrt(sum(b * b for b in embedding_b))
    if norm_a == 0 or norm_b == 0:
        raise ValueError("embedding 不能是零向量")
    return dot / (norm_a * norm_b)


async def save_upload_to_temp(file: UploadFile, prefix: str) -> str:
    content = await file.read()
    if len(content) == 0:
        raise ValueError("文件为空")
    if len(content) > config.MAX_FILE_SIZE:
        raise ValueError(f"文件过大，最大 {config.MAX_FILE_SIZE // (1024*1024)}MB")

    ext = os.path.splitext(file.filename or "audio.wav")[1] or ".wav"
    tmp_path = os.path.join(tempfile.gettempdir(), f"{prefix}_{uuid.uuid4().hex}{ext}")
    with open(tmp_path, "wb") as f:
        f.write(content)
    return tmp_path


# ---- FastAPI 应用 ----

@asynccontextmanager
async def lifespan(app: FastAPI):
    load_model()
    yield

app = FastAPI(title="Meeting ASR", description="会议语音识别 + 说话人分离", lifespan=lifespan)
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])


@app.get("/health")
async def health():
    return {
        "status": "ok",
        "model_loaded": model is not None,
        "streaming_model_loaded": streaming_model is not None,
    }


@app.websocket("/ws/transcribe/stream")
async def transcribe_stream(websocket: WebSocket):
    """实时流式转录。客户端发送 start JSON、二进制 PCM 音频块、end JSON。"""
    await websocket.accept()

    session_id = uuid.uuid4().hex
    cache = {}
    texts = []
    pending_chunk = None
    chunk_index = 0

    chunk_size = list(config.STREAM_CHUNK_SIZE)
    encoder_chunk_look_back = config.STREAM_ENCODER_CHUNK_LOOK_BACK
    decoder_chunk_look_back = config.STREAM_DECODER_CHUNK_LOOK_BACK

    try:
        start_message = await websocket.receive_json()
        if start_message.get("type") != "start":
            await websocket.send_json({"type": "error", "message": "第一条消息必须是 start"})
            await websocket.close(code=1003)
            return

        sample_rate = int(start_message.get("sample_rate", 16000))
        audio_format = start_message.get("format", "pcm_s16le")
        if sample_rate != 16000:
            await websocket.send_json({"type": "error", "message": "当前仅支持 16000Hz 音频"})
            await websocket.close(code=1003)
            return
        if audio_format != "pcm_s16le":
            await websocket.send_json({"type": "error", "message": "当前仅支持 pcm_s16le"})
            await websocket.close(code=1003)
            return

        chunk_size = start_message.get("chunk_size", chunk_size)
        encoder_chunk_look_back = int(
            start_message.get("encoder_chunk_look_back", encoder_chunk_look_back)
        )
        decoder_chunk_look_back = int(
            start_message.get("decoder_chunk_look_back", decoder_chunk_look_back)
        )

        loop = asyncio.get_event_loop()
        await loop.run_in_executor(executor, load_streaming_model)
        await websocket.send_json(
            {
                "type": "started",
                "session_id": session_id,
                "sample_rate": sample_rate,
                "format": audio_format,
                "chunk_size": chunk_size,
            }
        )

        while True:
            message = await websocket.receive()
            if "bytes" in message and message["bytes"] is not None:
                speech_chunk = pcm_s16le_to_float32(message["bytes"])
                if pending_chunk is not None:
                    text = await loop.run_in_executor(
                        executor,
                        do_streaming_transcribe,
                        pending_chunk,
                        cache,
                        False,
                        chunk_size,
                        encoder_chunk_look_back,
                        decoder_chunk_look_back,
                    )
                    if text:
                        texts.append(text)
                    await websocket.send_json(
                        {
                            "type": "partial",
                            "text": text,
                            "final": False,
                            "chunk_index": chunk_index,
                        }
                    )
                    chunk_index += 1
                pending_chunk = speech_chunk
                continue

            if "text" in message and message["text"] is not None:
                control = json.loads(message["text"])
                if control.get("type") != "end":
                    await websocket.send_json({"type": "error", "message": "未知控制消息"})
                    continue

                if pending_chunk is not None:
                    text = await loop.run_in_executor(
                        executor,
                        do_streaming_transcribe,
                        pending_chunk,
                        cache,
                        True,
                        chunk_size,
                        encoder_chunk_look_back,
                        decoder_chunk_look_back,
                    )
                    if text:
                        texts.append(text)
                    await websocket.send_json(
                        {
                            "type": "partial",
                            "text": text,
                            "final": True,
                            "chunk_index": chunk_index,
                        }
                    )

                await websocket.send_json(
                    {"type": "final", "text": "".join(texts), "final": True}
                )
                await websocket.close()
                return

    except WebSocketDisconnect:
        logger.info(f"流式转录连接断开: {session_id}")
    except Exception as e:
        logger.exception("流式转录失败")
        try:
            await websocket.send_json({"type": "error", "message": str(e)})
            await websocket.close(code=1011)
        except Exception:
            pass


@app.post("/transcribe")
async def transcribe(
    file: UploadFile = File(..., description="音频文件（wav/mp3/m4a/flac 等）"),
    num_speakers: Optional[int] = Form(default=None, description="说话人数量（不填则自动检测）"),
):
    """上传音频，返回带说话人标签的识别结果"""
    if model is None:
        raise HTTPException(503, "模型尚未加载")

    content = await file.read()
    if len(content) == 0:
        return {"code": 400, "message": "文件为空"}
    if len(content) > config.MAX_FILE_SIZE:
        return {"code": 400, "message": f"文件过大，最大 {config.MAX_FILE_SIZE // (1024*1024)}MB"}

    # 保存临时文件
    ext = os.path.splitext(file.filename or "audio.wav")[1] or ".wav"
    tmp_path = os.path.join(tempfile.gettempdir(), f"asr_{uuid.uuid4().hex}{ext}")

    try:
        with open(tmp_path, "wb") as f:
            f.write(content)

        logger.info(f"收到: {file.filename} ({len(content)/1024:.0f}KB)")

        loop = asyncio.get_event_loop()
        result = await loop.run_in_executor(executor, do_transcribe, tmp_path, num_speakers)

        return {"code": 200, "message": "success", "data": result}

    except Exception as e:
        logger.exception("识别失败")
        return {"code": 500, "message": str(e)}
    finally:
        if os.path.exists(tmp_path):
            os.remove(tmp_path)


@app.post("/voiceprint/extract")
async def voiceprint_extract(
    file: UploadFile = File(..., description="音频文件（wav/mp3/m4a/flac 等）"),
):
    """提取声纹 embedding；服务端不保存音频或声纹。"""
    if model is None:
        raise HTTPException(503, "模型尚未加载")

    tmp_path = None
    try:
        tmp_path = await save_upload_to_temp(file, "voiceprint")
        logger.info(f"声纹提取: {file.filename}")

        loop = asyncio.get_event_loop()
        embedding = await loop.run_in_executor(executor, extract_voiceprint, tmp_path)

        return {
            "code": 0,
            "message": "success",
            "data": {
                "embedding": embedding,
                "dimension": len(embedding),
            },
        }
    except ValueError as e:
        return {"code": 400, "message": str(e)}
    except Exception as e:
        logger.exception("声纹提取失败")
        return {"code": 500, "message": str(e)}
    finally:
        if tmp_path and os.path.exists(tmp_path):
            os.remove(tmp_path)


@app.post("/voiceprint/verify")
async def voiceprint_verify(
    audio_a: UploadFile = File(..., description="待比对音频"),
    audio_b: Optional[UploadFile] = File(default=None, description="另一段待比对音频"),
    embedding: Optional[str] = Form(default=None, description="调用方保存的声纹 embedding JSON"),
    threshold: float = Form(default=0.31, description="同一说话人判定阈值"),
):
    """比对两段音频，或比对音频与调用方传入的 embedding；服务端不保存任何声纹。"""
    if model is None:
        raise HTTPException(503, "模型尚未加载")
    if audio_b is None and embedding is None:
        return {"code": 400, "message": "请提供 audio_b 或 embedding"}
    if audio_b is not None and embedding is not None:
        return {"code": 400, "message": "audio_b 和 embedding 只能提供一个"}

    tmp_paths = []
    try:
        audio_a_path = await save_upload_to_temp(audio_a, "voiceprint")
        tmp_paths.append(audio_a_path)

        loop = asyncio.get_event_loop()
        embedding_a = await loop.run_in_executor(executor, extract_voiceprint, audio_a_path)

        if audio_b is not None:
            audio_b_path = await save_upload_to_temp(audio_b, "voiceprint")
            tmp_paths.append(audio_b_path)
            embedding_b = await loop.run_in_executor(executor, extract_voiceprint, audio_b_path)
        else:
            embedding_b = parse_embedding(embedding)

        score = cosine_similarity(embedding_a, embedding_b)

        return {
            "code": 0,
            "message": "success",
            "data": {
                "score": round(score, 5),
                "threshold": threshold,
                "same_speaker": score >= threshold,
                "dimension": len(embedding_a),
            },
        }
    except ValueError as e:
        return {"code": 400, "message": str(e)}
    except Exception as e:
        logger.exception("声纹比对失败")
        return {"code": 500, "message": str(e)}
    finally:
        for path in tmp_paths:
            if os.path.exists(path):
                os.remove(path)


if __name__ == "__main__":
    import uvicorn
    uvicorn.run("server:app", host=config.HOST, port=config.PORT, workers=1)
