#!/usr/bin/env bash
set -euo pipefail

MODEL_PATH="${MODEL_PATH:-models/model.gguf}"

SERVER=$(find "$GITHUB_WORKSPACE/llama-bin" -type f -name llama-server | head -1)
if [ -z "$SERVER" ]; then
  echo "找不到 llama-server"
  exit 1
fi
BIN_DIR=$(dirname "$SERVER")
export LD_LIBRARY_PATH="$BIN_DIR:${LD_LIBRARY_PATH:-}"
echo "BIN_DIR=$BIN_DIR"

# 1) 启动 llama-server（常驻）
nohup "$SERVER" -m "$MODEL_PATH" \
  --host 127.0.0.1 --port 8080 \
  -c 2048 -t "$(nproc)" \
  > /tmp/llama.log 2>&1 &
LLAMA_PID=$!

echo "等待 llama-server 就绪..."
ready=0
for i in $(seq 1 180); do
  if curl -sf http://127.0.0.1:8080/health >/dev/null 2>&1; then
    echo "ready after $((i*5))s"
    ready=1
    break
  fi
  if ! kill -0 "$LLAMA_PID" 2>/dev/null; then
    echo "llama-server 已退出，日志："
    tail -100 /tmp/llama.log
    exit 1
  fi
  sleep 5
done
if [ "$ready" -ne 1 ]; then
  echo "等待超时，日志尾部："
  tail -100 /tmp/llama.log
  exit 1
fi

# 2) 启动 busybox httpd
sudo apt-get update -qq && sudo apt-get install -y -qq busybox libgomp1
nohup busybox httpd -f -p 8000 -h "$GITHUB_WORKSPACE/www" \
  > /tmp/httpd.log 2>&1 &
sleep 2

# 3) 下载 bore 并前台运行
BORE_URL=$(curl -fsSL https://api.github.com/repos/ekzhang/bore/releases/latest \
  | grep -oE 'https://[^"]*x86_64-unknown-linux-musl\.tar\.gz' | head -1 || true)
if [ -z "$BORE_URL" ]; then
  BORE_URL="https://github.com/ekzhang/bore/releases/download/v0.5.3/bore-v0.5.3-x86_64-unknown-linux-musl.tar.gz"
fi
echo "Downloading bore: $BORE_URL"
curl -L --retry 3 -o /tmp/bore.tar.gz "$BORE_URL"
tar -xzf /tmp/bore.tar.gz -C /tmp
chmod +x /tmp/bore
/tmp/bore --version

echo "======================================================"
echo "下面输出的 bore.pub:PORT 就是公网地址"
echo "======================================================"
/tmp/bore local 8000 --to bore.pub
