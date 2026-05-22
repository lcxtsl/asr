# 会议 ASR 服务

会议语音识别 + 多人说话人分离，完全本地离线运行。

交接说明见 [HANDOFF.md](HANDOFF.md)，完整接口文档见 [API.md](API.md)。

---

## 你收到了什么

```
meeting-asr/
├── config.py / server.py / transcribe.py  
├── requirements.txt                         ← Python 依赖清单
├── docker-compose.yml                       ← 一键启动配置
├── docker/Dockerfile.cpu                    ← CPU 版容器定义
├── docker/Dockerfile.gpu                    ← GPU 版容器定义
├── models/                                  ← AI 模型（约 2GB，已下好）
└── audio/                                   ← 测试音频
```

模型已经打包在里面了，**构建完镜像后完全不需要网络**。

---

## 快速开始

### 前提：安装 Docker

| 系统 | 安装方式 |
|------|----------|
| Windows | [Docker Desktop](https://www.docker.com/products/docker-desktop/) |
| Linux | `curl -fsSL https://get.docker.com \| sh` |
| macOS | [Docker Desktop](https://www.docker.com/products/docker-desktop/) |

### 第一步：解压

```bash
tar xzf meeting-asr.tar.gz
cd meeting-asr
```

### 第二步：启动（首次需联网构建，之后离线）

```bash
# CPU 模式（通用，所有机器都能跑）
docker compose up asr-cpu

# GPU 模式（需要 NVIDIA 显卡，速度快 10 倍）
docker compose up asr-gpu
```

> 首次启动会自动构建镜像（下载 Python、PyTorch 等依赖），大约需要 10-20 分钟。
> **构建完成后，后续启动完全离线，几秒就好。**

### 第三步：使用

```bash
# 识别音频
curl -X POST http://localhost:8000/transcribe -F "file=@audio/20260404-1346.m4a"

# 健康检查
curl http://localhost:8000/health

# 浏览器打开交互式文档
# http://localhost:8000/docs
```

---

## 网络不好？用代理构建

如果构建时下载慢，可以加代理：

```bash
# 设置代理后构建
HTTP_PROXY=http://127.0.0.1:7890 HTTPS_PROXY=http://127.0.0.1:7890 docker compose build asr-cpu

# 构建完成后正常启动（不需要代理了）
docker compose up asr-cpu
```

---

## GPU 模式额外准备

需要 NVIDIA 显卡 + 驱动 + Container Toolkit：

**Windows：**
1. 安装 [NVIDIA 驱动](https://www.nvidia.com/drivers)
2. Docker Desktop 设置中启用 WSL 2 后端
3. `docker compose up asr-gpu`

**Linux：**
```bash
# 安装 NVIDIA Container Toolkit
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | \
  sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | \
  sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' | \
  sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
sudo apt-get update && sudo apt-get install -y nvidia-container-toolkit
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker

# 启动
docker compose up asr-gpu
```

---

## API 说明

完整请求字段、返回字段和声纹无状态边界见 [API.md](API.md)。实时流式转录说明见 [STREAMING_API_PLAN.md](STREAMING_API_PLAN.md)。

| 方法 | 路径 | 说明 |
|------|------|------|
| GET | `/health` | 健康检查 |
| POST | `/transcribe` | 音频转录 + 当前音频内的说话人分离 |
| WS | `/ws/transcribe/stream` | 专用流式模型实时转录 |
| POST | `/voiceprint/extract` | 提取声纹 embedding，不保存音频或声纹 |
| POST | `/voiceprint/verify` | 比对两段音频，或比对音频和调用方传入的 embedding |

### POST /transcribe

上传音频文件，返回带说话人标签的识别结果。

```bash
# 基本用法
curl -X POST http://localhost:8000/transcribe -F "file=@会议录音.m4a"

# 指定说话人数量（可提高分离准确度）
curl -X POST http://localhost:8000/transcribe -F "file=@会议录音.m4a" -F "num_speakers=5"
```

支持格式：wav, mp3, m4a, flac, ogg, wma, aac, opus, webm

### POST /voiceprint/extract

提取声纹 embedding。服务端不保存音频，也不保存 embedding。

```bash
curl -X POST http://localhost:8000/voiceprint/extract \
  -F "file=@用户录音.wav"
```

### POST /voiceprint/verify

比对两段音频：

```bash
curl -X POST http://localhost:8000/voiceprint/verify \
  -F "audio_a=@用户录音A.wav" \
  -F "audio_b=@用户录音B.wav"
```

或比对音频和调用方自己保存的 embedding：

```bash
curl -X POST http://localhost:8000/voiceprint/verify \
  -F "audio_a=@用户录音.wav" \
  -F 'embedding=[1.2609, 0.2966]' \
  -F "threshold=0.31"
```

### GET /health

```bash
curl http://localhost:8000/health
# {"status":"ok","model_loaded":true}
```

---

## 配置（环境变量）

| 变量 | 默认值 | 说明 |
|------|--------|------|
| `ASR_DEVICE` | 自动检测 | `cpu` 或 `cuda:0` |
| `ASR_PORT` | 8000 | 服务端口 |
| `BATCH_SIZE_S` | 300 | 动态 batch 音频时长（秒） |

修改端口示例：
```bash
ASR_PORT=9000 docker compose up asr-cpu
# 服务在 http://localhost:9000
```

---

## 常见问题

**Q: 首次 `docker compose up` 很慢？**
A: 首次需要构建镜像（下载依赖），约 10-20 分钟。之后秒启动。

**Q: 构建时报网络错误？**
A: 加代理：`HTTP_PROXY=http://127.0.0.1:7890 HTTPS_PROXY=http://127.0.0.1:7890 docker compose build asr-cpu`

**Q: GPU 版报错 "could not select device driver"？**
A: 需要安装 NVIDIA Container Toolkit，参考上面 GPU 部分。

**Q: 识别速度？**
A: CPU 约 3:1（3 分钟音频 → 1 分钟处理），GPU 约 30:1。

**Q: 停止服务？**
A: `docker compose down`

**Q: 后台运行？**
A: `docker compose up -d asr-cpu`
