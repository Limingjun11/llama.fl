#!/usr/bin/env bash
set -e

# 1) 下载并解压 llama.cpp 预编译包
mkdir -p llama-bin
LLAMA_URL="https://github.com/ggml-org/llama.cpp/releases/download/b13435/llama-b13435-bin-ubuntu-x64.tar.gz"
echo "下载 llama.cpp: $LLAMA_URL"
curl -L --retry 3 -o /tmp/llama.tar.gz "$LLAMA_URL"
tar -xzf /tmp/llama.tar.gz -C llama-bin

SERVER=$(find llama-bin -type f -name llama-server | head -1)
if [ -z "$SERVER" ]; then
  echo "没找到 llama-server"
  find llama-bin -maxdepth 4 -type f | head -80
  exit 1
fi
chmod +x "$SERVER"
BIN_DIR=$(dirname "$SERVER")
export LD_LIBRARY_PATH="$BIN_DIR:${LD_LIBRARY_PATH:-}"
echo "llama-server: $SERVER"
"$SERVER" --version || true

# 2) 下载模型
mkdir -p models
MODEL_URL="https://huggingface.co/unsloth/DeepSeek-R1-Distill-Qwen-14B-GGUF/resolve/main/DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf"
echo "下载模型: $MODEL_URL"
curl -L --retry 5 --retry-delay 5 -o models/model.gguf "$MODEL_URL"
ls -lh models/model.gguf

# 3) 启动 llama-server（监听 0.0.0.0，开启内置 WebUI 和 OpenAI API）
echo "启动 llama-server..."
nohup "$SERVER" \
  -m models/model.gguf \
  --host 0.0.0.0 --port 8080 \
  -a deepseek-r1-14b \
  -t "$(nproc)" \
  --jinja \
  > /tmp/llama.log 2>&1 &
LLAMA_PID=$!

ready=0
for i in $(seq 1 180); do
  if curl -sf http://127.0.0.1:8080/health >/dev/null 2>&1; then
    echo "llama-server ready after $((i*5))s"
    ready=1; break
  fi
  if ! kill -0 "$LLAMA_PID" 2>/dev/null; then
    echo "llama-server 退出，日志："
    tail -100 /tmp/llama.log
    exit 1
  fi
  sleep 5
done
if [ "$ready" -ne 1 ]; then
  echo "llama-server 启动超时："
  tail -100 /tmp/llama.log
  exit 1
fi

# 4) 下载 cloudflared 并只开一条隧道
CF_URL="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64"
echo "下载 cloudflared: $CF_URL"
curl -L --retry 3 -o /tmp/cloudflared "$CF_URL"
chmod +x /tmp/cloudflared
/tmp/cloudflared --version

echo "=========================================================="
echo "隧道就绪后，下面输出的 https://xxx.trycloudflare.com 同时是："
echo "  - 内置 WebUI:      https://xxx.trycloudflare.com/"
echo "  - OpenAI API Base: https://xxx.trycloudflare.com/v1"
echo "  - 模型名:          deepseek-r1-14b"
echo "=========================================================="
exec /tmp/cloudflared tunnel --url http://127.0.0.1:8080 --no-autoupdate
