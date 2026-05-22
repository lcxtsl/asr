# 实时流式转录接口方案

本文档描述实时流式转录接口方案。当前服务已提供离线转录 `/transcribe`、声纹提取 `/voiceprint/extract`、声纹比对 `/voiceprint/verify` 和实时流式转录 `/ws/transcribe/stream`；流式转录作为独立通道实现，不影响现有接口。

## 结论

FunASR 支持流式识别，但需要使用专用流式模型：

```text
paraformer-zh-streaming
```

当前项目打包的本地模型是：

```text
models/paraformer-zh
```

它是 SeACoParaformer 热词/非流式模型。它可以被强行按小块调用，但不是正式实时方案，输出质量和性能都不适合直接用于流式接口。

因此，实时接口应单独加载 `paraformer-zh-streaming`，并将该模型加入离线包或镜像。

## 已验证结果

### 当前非流式模型切片测试

用当前 `models/paraformer-zh` 按 600ms 分块调用：

- 可以调用成功
- 输出不稳定，例如出现空结果和错误片段
- CPU 上单块耗时约 0.7s 到 0.8s，大于或接近 600ms 音频块
- 不建议用于实时流式生产接口

### 专用流式模型测试

测试模型：

```text
paraformer-zh-streaming
```

FunASR 自动解析到：

```text
iic/speech_paraformer-large_asr_nat-zh-cn-16k-common-vocab8404-online
```

本机测试时该模型不在项目 `models/` 目录内，已由 ModelScope 下载到缓存：

```text
/Users/hansen/.cache/modelscope/hub/models/iic/speech_paraformer-large_asr_nat-zh-cn-16k-common-vocab8404-online
```

测试配置：

```python
chunk_size = [0, 10, 5]
encoder_chunk_look_back = 4
decoder_chunk_look_back = 1
chunk_stride = chunk_size[1] * 960
```

含义：

- 每次输入 600ms 音频
- 未来信息约 300ms
- 最后一块设置 `is_final=True`

测试输出：

```text
chunk 2: 欢
chunk 3: 迎大家
chunk 4: 来到
chunk 5: 哒社区
chunk 6: 进行
chunk 7: 体验
final_text: 欢迎大家来到哒社区进行体验
```

结论：专用流式模型可用，适合作为实时流式接口的模型基础。

## 推荐接口形态

实时音频建议使用 WebSocket，而不是普通 HTTP POST。

已新增：

```text
WS /ws/transcribe/stream
```

原因：

- 客户端需要持续发送音频块
- 服务端需要持续返回中间识别结果
- WebSocket 能自然表达双向流
- 不影响现有 `/transcribe` 的离线文件上传流程

## 消息协议

### 1. 开始消息

客户端连接后先发送 JSON：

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

字段说明：

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| `type` | string | 是 | 固定为 `start` |
| `sample_rate` | integer | 是 | 推荐固定 16000 |
| `format` | string | 是 | 推荐 `pcm_s16le` |
| `chunk_size` | array | 否 | 默认 `[0, 10, 5]` |
| `encoder_chunk_look_back` | integer | 否 | 默认 4 |
| `decoder_chunk_look_back` | integer | 否 | 默认 1 |

服务端返回：

```json
{
  "type": "started",
  "session_id": "uuid",
  "sample_rate": 16000
}
```

### 2. 音频消息

客户端持续发送二进制音频帧。

推荐每帧：

```text
600ms, 16kHz, mono, pcm_s16le
```

计算方式：

```text
16000 samples/s * 0.6s * 2 bytes = 19200 bytes
```

如果客户端采集的是 webm、opus、m4a 等压缩格式，不建议直接送入流式模型。应在客户端或服务端先转成 16k 单声道 PCM。第一版建议只支持 PCM，降低实时链路复杂度。

### 3. 中间结果

服务端每处理一个音频块后返回：

```json
{
  "type": "partial",
  "text": "欢迎",
  "final": false,
  "chunk_index": 3
}
```

字段说明：

| 字段 | 类型 | 说明 |
|------|------|------|
| `type` | string | `partial` |
| `text` | string | 本块新增文本 |
| `final` | boolean | 是否最终结果 |
| `chunk_index` | integer | 当前块序号 |

### 4. 结束消息

客户端发送：

```json
{
  "type": "end"
}
```

服务端将最后一块设置 `is_final=True`，并返回：

```json
{
  "type": "final",
  "text": "欢迎大家来到哒社区进行体验",
  "final": true
}
```

然后服务端可以主动关闭连接，或等待客户端关闭。

### 5. 错误消息

```json
{
  "type": "error",
  "message": "错误原因"
}
```

## 服务端处理流程

每个 WebSocket 连接维护独立状态：

```python
cache = {}
texts = []
chunk_index = 0
```

处理音频块：

```python
res = streaming_model.generate(
    input=speech_chunk,
    cache=cache,
    is_final=is_final,
    chunk_size=chunk_size,
    encoder_chunk_look_back=encoder_chunk_look_back,
    decoder_chunk_look_back=decoder_chunk_look_back,
)
```

`cache` 只能绑定当前连接，不能跨用户、跨连接复用。

## 和现有接口的关系

现有接口保持不变：

- `POST /transcribe`：离线文件转录，支持说话人分离
- `POST /voiceprint/extract`：无状态声纹提取
- `POST /voiceprint/verify`：无状态声纹比对

流式接口只负责实时 ASR：

- `WS /ws/transcribe/stream`：实时转录

第一版不建议在流式接口里做说话人分离和声纹识别。原因：

- 说话人分离通常依赖更长上下文
- 声纹识别需要足够语音片段才稳定
- 会显著增加延迟和接口复杂度

后续可以做二阶段增强：

1. WebSocket 实时返回文字。
2. 客户端或服务端在会话结束后调用 `/transcribe` 或声纹接口做离线增强。

## 模型打包建议

如果要离线部署实时流式接口，需要把流式模型加入项目或镜像。

建议目录：

```text
models/paraformer-zh-streaming/
```

新增配置项：

```text
STREAM_ASR_MODEL=models/paraformer-zh-streaming
```

服务启动时不会立即加载流式模型；第一次连接 `/ws/transcribe/stream` 时会懒加载 `STREAM_ASR_MODEL`。这样可以避免所有部署都默认多加载一个大模型。

## 测试方案

### 模型级测试

使用本地音频切成 600ms 块，逐块调用 `model.generate(...)`，确认：

- 每块不会报错
- 中间结果能陆续返回
- `is_final=True` 后最终文本完整

### 接口级测试

实现 WebSocket 后，用脚本模拟客户端：

1. 连接 `/ws/transcribe/stream`
2. 发送 `start`
3. 读取 wav，转成 16k mono PCM
4. 每 600ms 发送一帧二进制
5. 接收 `partial`
6. 发送 `end`
7. 校验 `final.text`

### 性能测试

需要分别在 CPU、GPU、NPU 上测：

- 首包延迟
- 每块推理耗时
- 端到端延迟
- 并发连接数
- 内存占用

当前本机 CPU 测试中，专用流式模型单块耗时约 0.5s 到 0.6s，接近 600ms 音频块。生产实时体验建议优先使用 GPU/NPU。
