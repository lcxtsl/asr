# NPU 镜像打包部署指南

## 背景

从租赁的昇腾 910B 服务器上，把完整运行环境（CANN + torch_npu + FunASR + 模型）打包成 Docker 镜像，部署到内网 K8s。

镜像内自带一切，不依赖宿主机的 CANN 安装，避免版本不匹配问题。

---

## 租赁服务器连接信息

| 项目 | 值 |
|------|-----|
| 主机 | `connect.gda1.seetacloud.com` |
| 端口 | `17018` |
| 用户 | `root` |
| 密码 | `efx64j6fERbN` |
| 打包文件 | `/root/autodl-tmp/meeting-asr-full.tar.gz`（7.6GB） |
| MD5 | `680100433b725cf9aa5e8086f127d56c` |

---

## 第一步：从租赁服务器下载 tar.gz

### 方式 A：Windows PowerShell 用 SCP 下载（推荐）

Windows 10+ 自带 scp，打开 PowerShell：

```powershell
scp -P 17018 root@connect.gda1.seetacloud.com:/root/autodl-tmp/meeting-asr-full.tar.gz D:\meeting-asr-full.tar.gz
```

输入密码：`efx64j6fERbN`

### 方式 B：Windows 用 WinSCP / FileZilla（图形界面）

1. 打开 WinSCP 或 FileZilla
2. 新建连接，协议选 SFTP
3. 填入上面的连接信息
4. 连接后进入 `/root/autodl-tmp/`
5. 把 `meeting-asr-full.tar.gz` 拖到本地（比如 `D:\`）

### 方式 C：在租赁服务器上起 HTTP 下载

先 SSH 连上去：
```powershell
ssh -p 17018 root@connect.gda1.seetacloud.com
```

然后在服务器上执行：
```bash
cd /root/autodl-tmp && python3 -m http.server 8080
```

浏览器访问 `http://connect.gda1.seetacloud.com:映射端口/meeting-asr-full.tar.gz`

> 注意：租赁服务器的端口映射需要在平台（AutoDL）控制台查看

---

## 第二步：在 Windows 上构建 Docker 镜像

### 前提

1. 安装 [Docker Desktop](https://www.docker.com/products/docker-desktop/)
2. Docker Desktop 设置中启用 **"Use containerd for pulling and storing images"**（支持多平台镜像）

### 2.1 创建 Dockerfile

在 `meeting-asr-full.tar.gz` 所在目录，创建文件 `Dockerfile`：

```dockerfile
FROM scratch
ADD meeting-asr-full.tar.gz /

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
```

### 2.2 构建镜像

打开 PowerShell，进入 tar.gz 和 Dockerfile 所在目录：

```powershell
# 构建 ARM64 镜像（910B 是 ARM 架构）
docker buildx build --platform linux/arm64 --provenance=false --sbom=false -t meeting-asr:npu --load .
```

> 这一步会比较慢，因为要解压 5-6GB 的 tar.gz。耐心等待。

### 2.3 验证镜像

```powershell
docker images | findstr meeting-asr
# 应该看到 meeting-asr:npu 镜像
```

---

## 第三步：推送到阿里云 ACR

### 3.1 登录 ACR

```powershell
docker login crpi-h5ujs5q57e0e72tz.cn-shanghai.personal.cr.aliyuncs.com
# 输入阿里云 ACR 的用户名和密码
```

### 3.2 打 tag 并推送

```powershell
# 打 tag
docker tag meeting-asr:npu crpi-h5ujs5q57e0e72tz.cn-shanghai.personal.cr.aliyuncs.com/dream_acr/meeting-asr:npu

# 推送（约 5-6GB，需要一些时间）
docker push crpi-h5ujs5q57e0e72tz.cn-shanghai.personal.cr.aliyuncs.com/dream_acr/meeting-asr:npu
```

---

## 第四步：K8s 内网部署

### 4.1 在 K8s worker 节点拉取镜像

SSH 到有 NPU 的 worker 节点（比如 worker01-910b）：

```bash
# 从阿里云 ACR 拉取
ctr -n k8s.io image pull crpi-h5ujs5q57e0e72tz.cn-shanghai.personal.cr.aliyuncs.com/dream_acr/meeting-asr:npu

# 打内网 Harbor tag
ctr -n k8s.io image tag \
  crpi-h5ujs5q57e0e72tz.cn-shanghai.personal.cr.aliyuncs.com/dream_acr/meeting-asr:npu \
  172.20.242.100:30500/dream_acr/meeting-asr:npu

# 推到内网 Harbor
ctr -n k8s.io image push --plain-http 172.20.242.100:30500/dream_acr/meeting-asr:npu
```

### 4.2 部署到 K8s

```bash
kubectl apply -f k8s/deployment-npu.yaml
```

### 4.3 验证

```bash
# 查看 Pod 状态
kubectl get pods -n test -l app=meeting-asr

# 查看日志
kubectl logs -f -n test -l app=meeting-asr

# 测试接口（需要先 port-forward 或通过 Service 访问）
kubectl port-forward -n test svc/meeting-asr 8000:8000
curl http://localhost:8000/health
```

---

## 实际地址信息

| 用途 | 地址 |
|------|------|
| 阿里云 ACR | `crpi-h5ujs5q57e0e72tz.cn-shanghai.personal.cr.aliyuncs.com/dream_acr/meeting-asr` |
| 内网 Harbor | `172.20.242.100:30500/dream_acr/meeting-asr` |
| NPU 节点 | `worker01-910b` |
| K8s 命名空间 | `test` |

---

## 关于 /sys /proc /dev 等目录

打包时排除了这些目录，这是正确的：

- `/proc` `/sys` `/dev` `/run` — Linux 内核运行时动态生成的虚拟文件系统，Docker 容器启动时自动挂载
- `/tmp` — 临时文件，不需要
- `/var/cache` `/var/log` — 缓存和日志，不需要

所有 Docker 镜像都不包含这些，这是标准做法。

---

## 排错

**Q: 镜像启动后报 `npu` device not found？**

确认 K8s 节点上有昇腾驱动，且 Pod 能访问 `/dev/davinci*` 设备。如果用的是手动挂载方式，检查 deployment yaml 里的 volumes 配置。

**Q: 镜像太大，push 超时？**

可以分层推送，或者直接在 worker 节点上用 `ctr image import` 导入：
```bash
# 把 tar.gz 拷贝到 worker 节点
scp meeting-asr-full.tar.gz root@worker01-910b:/tmp/

# 直接导入（跳过 ACR）
# 需要先用 docker import 转成镜像 tar，或者用 buildah/nerdctl
nerdctl --namespace k8s.io load -i meeting-asr-image.tar
```

**Q: `docker buildx build` 报错不支持 linux/arm64？**

Docker Desktop 设置 → Features in development → 启用 "Use containerd image store"。或者：
```powershell
docker run --rm --privileged multiarch/qemu-user-static --reset -p yes
```
