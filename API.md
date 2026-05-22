# API 文档

Meeting ASR 提供转录、说话人分离、实时流式转录、声纹提取和声纹比对能力。服务端只负责推理计算，不负责保存业务数据。

实时流式转录接口使用专用流式模型，详细说明见 [STREAMING_API_PLAN.md](STREAMING_API_PLAN.md)。

## 通用说明

Base URL:

```text
http://localhost:8000
```

通用返回结构：

```json
{
  "code": 0,
  "message": "success",
  "data": {}
}
```

错误时通常返回：

```json
{
  "code": 400,
  "message": "错误原因"
}
```

上传文件大小受 `MAX_FILE_SIZE` 控制，默认最大 500MB。

支持音频格式：wav, mp3, m4a, flac, ogg, wma, aac, opus, webm。

## 数据边界

服务端不负责存储以下内容：

- 原始音频文件
- 转录结果
- 声纹 embedding
- 用户和声纹的绑定关系
- 用户身份、权限、生命周期管理

接口收到音频后会临时写入系统临时目录，推理完成或失败后删除临时文件。

声纹相关接口只返回或使用 embedding。调用方如果需要“用户 A 的声纹”，应在自己的系统中保存 embedding，并维护用户和 embedding 的关系。

## GET /health

健康检查。

### 请求示例

```bash
curl http://localhost:8000/health
```

### 返回示例

```json
{
  "status": "ok",
  "model_loaded": true
}
```

## POST /transcribe

上传音频，返回文本和当前音频内部的说话人分离结果。

注意：返回的 `speaker_0`、`speaker_1` 只表示当前音频内的临时说话人标签，不代表真实用户身份，也不会跨请求记忆。

### 请求字段

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| `file` | file | 是 | 音频文件 |
| `num_speakers` | integer | 否 | 指定说话人数量；不填则自动检测 |

### 请求示例

```bash
curl -X POST http://localhost:8000/transcribe \
  -F "file=@会议录音.m4a"
```

```bash
curl -X POST http://localhost:8000/transcribe \
  -F "file=@会议录音.m4a" \
  -F "num_speakers=5"
```

### 返回示例

```json
{
  "code": 0,
  "message": "success",
  "data": {
    "text": "大家好，今天的短会主要同步本周各岗位工作进度...",
    "duration": 114.3,
    "segments": [
      {
        "speaker": "speaker_1",
        "start": 1.96,
        "end": 6.56,
        "text": "今天的短会主要同步本周各岗位工作进度协调，"
      },
      {
        "speaker": "speaker_2",
        "start": 15.18,
        "end": 16.08,
        "text": "好的，李姐。"
      }
    ]
  }
}
```

### 返回字段

| 字段 | 类型 | 说明 |
|------|------|------|
| `data.text` | string | 完整转录文本 |
| `data.duration` | number | 识别出的音频时长，单位秒 |
| `data.segments` | array | 分段结果 |
| `data.segments[].speaker` | string | 当前音频内的临时说话人标签 |
| `data.segments[].start` | number | 分段开始时间，单位秒 |
| `data.segments[].end` | number | 分段结束时间，单位秒 |
| `data.segments[].text` | string | 分段文本 |

## WS /ws/transcribe/stream

实时流式转录。该接口使用专用流式模型 `STREAM_ASR_MODEL`，默认是 `paraformer-zh-streaming`。

当前接口只负责实时 ASR，不做说话人分离和声纹识别。

### 消息流程

1. 客户端连接 WebSocket。
2. 客户端发送 `start` JSON。
3. 客户端持续发送 16k 单声道 `pcm_s16le` 二进制音频块。
4. 服务端持续返回 `partial` JSON。
5. 客户端发送 `end` JSON。
6. 服务端返回 `final` JSON 并关闭连接。

### 开始消息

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

服务端返回：

```json
{
  "type": "started",
  "session_id": "uuid",
  "sample_rate": 16000,
  "format": "pcm_s16le",
  "chunk_size": [0, 10, 5]
}
```

### 音频消息

发送二进制音频帧：

```text
600ms, 16kHz, mono, pcm_s16le
```

推荐每帧大小：

```text
16000 * 0.6 * 2 = 19200 bytes
```

### 中间结果

```json
{
  "type": "partial",
  "text": "欢迎",
  "final": false,
  "chunk_index": 3
}
```

### 结束消息

```json
{
  "type": "end"
}
```

服务端最终返回：

```json
{
  "type": "final",
  "text": "欢迎大家来到哒社区进行体验",
  "final": true
}
```

## POST /voiceprint/extract

提取音频中的声纹 embedding。

服务端不保存音频，也不保存 embedding。调用方应自行保存返回的 embedding，并自行绑定用户。

### 请求字段

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| `file` | file | 是 | 音频文件 |

### 请求示例

```bash
curl -X POST http://localhost:8000/voiceprint/extract \
  -F "file=@用户录音.wav"
```

### 返回示例

```json
{
  "code": 0,
  "message": "success",
  "data": {
    "embedding": [1.2609, 0.2966],
    "dimension": 192
  }
}
```

### 返回字段

| 字段 | 类型 | 说明 |
|------|------|------|
| `data.embedding` | number[] | 声纹向量，当前 CAM++ 模型为 192 维 |
| `data.dimension` | integer | embedding 维度 |

## POST /voiceprint/verify

声纹比对。支持两种模式：

- 音频和音频比对：`audio_a + audio_b`
- 音频和调用方保存的 embedding 比对：`audio_a + embedding`

`audio_b` 和 `embedding` 二选一，不能同时提供。

### 请求字段

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| `audio_a` | file | 是 | 待比对音频 |
| `audio_b` | file | 否 | 另一段待比对音频 |
| `embedding` | string | 否 | JSON 格式 embedding，可传数组或 `{ "embedding": [...] }` |
| `threshold` | number | 否 | 判定阈值，默认 0.31；越高越严格 |

### 请求示例：音频比音频

```bash
curl -X POST http://localhost:8000/voiceprint/verify \
  -F "audio_a=@用户录音A.wav" \
  -F "audio_b=@用户录音B.wav"
```

### 请求示例：音频比 embedding

```bash
curl -X POST http://localhost:8000/voiceprint/verify \
  -F "audio_a=@用户录音.wav" \
  -F 'embedding=[1.2609, 0.2966]' \
  -F "threshold=0.31"
```

也可以传对象：

```bash
curl -X POST http://localhost:8000/voiceprint/verify \
  -F "audio_a=@用户录音.wav" \
  -F 'embedding={"embedding":[1.2609,0.2966]}' \
  -F "threshold=0.31"
```

### 返回示例

```json
{
  "code": 0,
  "message": "success",
  "data": {
    "score": 0.87342,
    "threshold": 0.31,
    "same_speaker": true,
    "dimension": 192
  }
}
```

### 返回字段

| 字段 | 类型 | 说明 |
|------|------|------|
| `data.score` | number | 两个声纹向量的余弦相似度 |
| `data.threshold` | number | 本次判定使用的阈值 |
| `data.same_speaker` | boolean | `score >= threshold` 时为 true |
| `data.dimension` | integer | 参与比对的 embedding 维度 |

## 推荐调用流程

### 注册声纹

1. 调用方采集用户音频。
2. 调用 `/voiceprint/extract` 获取 embedding。
3. 调用方在自己的系统里保存 embedding，并绑定用户 ID。

服务端不会保存该 embedding。

### 识别声纹

1. 调用方上传待识别音频。
2. 调用 `/voiceprint/verify`，传入待识别音频和调用方保存的某个用户 embedding。
3. 根据 `score` 和 `same_speaker` 判断是否匹配。

如果调用方需要在多个用户中查找最相似用户，可以对候选 embedding 逐个调用 `/voiceprint/verify`，或在调用方系统中自行做向量检索和排序。

## 阈值说明

默认阈值是 `0.31`，来自 CAM++ 示例配置。它适合做初始值，但不同录音设备、噪声环境、语音时长会影响分数。

建议调用方根据真实业务数据校准阈值：

- 阈值越高，误认风险越低，但更容易拒绝同一人。
- 阈值越低，更容易通过，但误认风险更高。

## 隐私说明

声纹 embedding 属于敏感生物特征数据。虽然本服务不保存 embedding，但调用方保存和使用 embedding 时，应自行处理用户授权、加密存储、访问控制和删除策略。
