# ASR 服务交接说明

本文档用于给同事交接当前 ASR 服务能力、接口、模型、数据边界、测试结果和部署注意事项。

## 当前能力

服务基于 FastAPI + FunASR，当前提供以下能力：

| 能力 | 接口 | 说明 |
|------|------|------|
| 健康检查 | `GET /health` | 查看服务和模型加载状态 |
| 离线转录 | `POST /transcribe` | 上传完整音频文件，返回文本和说话人分段 |
| 实时流式转录 | `WS /ws/transcribe/stream` | WebSocket 持续发送 PCM 音频块，持续返回识别结果 |
| 声纹提取 | `POST /voiceprint/extract` | 从音频中提取声纹 embedding |
| 声纹比对 | `POST /voiceprint/verify` | 比对两段音频，或比对音频和已有 embedding |

详细接口说明见 [API.md](API.md)。

## 数据边界

服务端只提供推理能力，不负责保存业务数据。

服务端不保存：

- 原始音频文件
- 转录结果
- 声纹 embedding
- 用户和声纹的绑定关系
- 用户身份、权限、生命周期管理

`/transcribe`、`/voiceprint/extract`、`/voiceprint/verify` 接口收到上传音频后，会临时写入系统临时目录，推理完成或失败后删除临时文件。

声纹接口只返回或使用 embedding。如果业务侧需要“用户 1 / 用户 2 / 某个员工”的长期声纹，应由调用方系统自行保存 embedding，并维护用户与 embedding 的绑定关系。

## 模型目录

当前项目已包含本地模型：

```text
models/paraformer-zh              离线 ASR 模型
models/paraformer-zh-streaming    专用实时流式 ASR 模型
models/fsmn-vad                   VAD 模型
models/ct-punc                    标点模型
models/cam++                      声纹模型
```

其中 `models/paraformer-zh-streaming` 是本次新增的专用流式模型，约 848M。不要用离线模型强行切块做实时转录，实时接口应使用这个专用流式模型。

模型解析逻辑在 [config.py](config.py)：

- 优先使用环境变量指定的模型路径
- 其次使用项目 `models/` 下的本地目录
- 如果本地不存在，才使用在线模型名

生产离线部署建议显式指定：

```bash
STREAM_ASR_MODEL=models/paraformer-zh-streaming
```

## 启动方式

安装依赖后启动：

```bash
python server.py
```

指定端口和流式模型：

```bash
ASR_PORT=8000 STREAM_ASR_MODEL=models/paraformer-zh-streaming python server.py
```

健康检查：

```bash
curl http://127.0.0.1:8000/health
```

正常返回示例：

```json
{
  "status": "ok",
  "model_loaded": true,
  "streaming_model_loaded": true
}
```

`streaming_model_loaded` 在第一次 WebSocket 流式连接后会变成 `true`，因为流式模型是懒加载。

## 离线转录接口

请求：

```bash
curl -X POST http://127.0.0.1:8000/transcribe \
  -F "file=@会议录音.m4a"
```

指定说话人数：

```bash
curl -X POST http://127.0.0.1:8000/transcribe \
  -F "file=@会议录音.m4a" \
  -F "num_speakers=5"
```

返回中的 `speaker_0`、`speaker_1` 只表示当前音频内部的临时说话人标签，不代表真实用户身份，也不会跨请求记忆。

## 实时流式转录接口

接口：

```text
WS /ws/transcribe/stream
```

推荐客户端发送：

```text
16kHz, mono, pcm_s16le, 每块 600ms
```

开始消息：

```json
{
  "type": "start",
  "sample_rate": 16000,
  "format": "pcm_s16le",
  "chunk_size": [0, 10, 5],
  "encoder_chunk_look_back": 4,
  "decoder_chunk_look_back": 1
}
```

随后持续发送二进制 PCM 音频块。

中间结果：

```json
{
  "type": "partial",
  "text": "欢迎",
  "final": false,
  "chunk_index": 3
}
```

结束消息：

```json
{
  "type": "end"
}
```

最终结果：

```json
{
  "type": "final",
  "text": "欢迎大家来到哒社区进行体验",
  "final": true
}
```

当前流式接口只做实时 ASR，不做说话人分离和声纹识别。流式方案的更多说明见 [STREAMING_API_PLAN.md](STREAMING_API_PLAN.md)。

## 声纹接口

### 提取声纹

```bash
curl -X POST http://127.0.0.1:8000/voiceprint/extract \
  -F "file=@用户录音.wav"
```

返回：

```json
{
  "code": 0,
  "message": "success",
  "data": {
    "embedding": [0.1, 0.2],
    "dimension": 192
  }
}
```

### 声纹比对

两段音频比对：

```bash
curl -X POST http://127.0.0.1:8000/voiceprint/verify \
  -F "audio_a=@用户A_1.wav" \
  -F "audio_b=@用户A_2.wav"
```

音频和已有 embedding 比对：

```bash
curl -X POST http://127.0.0.1:8000/voiceprint/verify \
  -F "audio_a=@用户录音.wav" \
  -F 'embedding=[0.1,0.2,0.3]'
```

返回：

```json
{
  "code": 0,
  "message": "success",
  "data": {
    "score": 0.69,
    "threshold": 0.55,
    "same_speaker": true,
    "dimension": 192
  }
}
```

默认阈值是 `0.55`，后续建议结合真实业务录音调优。

## 已完成测试

### 基础编译测试

```bash
venv/bin/python -m py_compile server.py config.py transcribe.py
```

结果：通过。

### 声纹测试

已使用 `models/cam++/examples/` 下的示例音频测试：

- `/voiceprint/extract` 返回 192 维 embedding
- 同一说话人音频比对 `same_speaker=true`
- 不同说话人音频比对 `same_speaker=false`
- 音频 + embedding 模式可用

### 流式测试

已启动服务：

```bash
ASR_PORT=8013 STREAM_ASR_MODEL=models/paraformer-zh-streaming venv/bin/python server.py
```

使用 `models/paraformer-zh/example/asr_example.wav` 转成 16k PCM 分片，通过 WebSocket 发送到：

```text
ws://127.0.0.1:8013/ws/transcribe/stream
```

测试结果：

- WebSocket 连接成功
- `started` 返回正常
- 多段 `partial` 返回正常
- `final` 返回正常
- `/health` 返回 `streaming_model_loaded=true`

本机 CPU 测试最终文本：

```text
欢迎大家来到da社进行体验验
```

说明：链路和模型加载已验证可用，但 WebSocket PCM 路径下还有轻微识别偏差。后续应使用真实前端麦克风采集音频继续调试 PCM 编码、分片时长和设备性能。生产建议使用 GPU 或 NPU。

## 打包说明

模型打包脚本：

```bash
scripts/pack_models.sh
```

该脚本现在会打包：

```text
paraformer-zh
paraformer-zh-streaming
fsmn-vad
ct-punc
cam++
```

给同事发压缩包时，建议包含：

- 源码
- 文档
- Docker/K8s 脚本
- `models/` 本地模型

建议排除：

- `venv/`
- `__pycache__/`
- `.DS_Store`
- 根目录 `audio/` 下的业务音频

同事收到后重新安装依赖即可，不需要使用你的本地虚拟环境。

## 代码入口

主要文件：

| 文件 | 说明 |
|------|------|
| [server.py](server.py) | FastAPI 服务、转录接口、声纹接口、WebSocket 流式接口 |
| [config.py](config.py) | 模型路径、设备、端口、推理参数 |
| [transcribe.py](transcribe.py) | 命令行转录脚本 |
| [API.md](API.md) | 完整接口文档 |
| [STREAMING_API_PLAN.md](STREAMING_API_PLAN.md) | 实时流式转录方案说明 |
| [部署指南.md](部署指南.md) | 部署说明 |
| [scripts/pack_models.sh](scripts/pack_models.sh) | 模型打包脚本 |

