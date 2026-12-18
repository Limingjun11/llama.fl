#!/usr/bin/env bash
set -e

# 0) 准备依赖
sudo apt-get update -qq
sudo apt-get install -y -qq busybox unzip libgomp1

# 1) 下载 llama.cpp 预编译 linux cpu 二进制
mkdir -p llama-bin
URL=""

LATEST_ASSET=$(curl -fsSL "https://api.github.com/repos/ggml-org/llama.cpp/releases/latest" \
  | grep -oE 'https://[^"]*nightly-tag\.txt' | head -1 || true)

if [ -n "$LATEST_ASSET" ]; then
  BUILD=$(curl -fsSL "$LATEST_ASSET" | tr -d '[:space:]\r\n')
  echo "nightly-tag: [$BUILD]"
  if [ -n "$BUILD" ]; then
    for ext in zip tar.gz; do
      CANDIDATE="https://github.com/ggml-org/llama.cpp/releases/download/${BUILD}/llama-${BUILD}-bin-ubuntu-x64.${ext}"
      if curl -fsSLI "$CANDIDATE" >/dev/null 2>&1; then
        URL="$CANDIDATE"
        break
      fi
    done
  fi
fi

if [ -z "$URL" ]; then
  echo "遍历 release 列表找 ubuntu x64 资产..."
  ALL_URLS=$(curl -fsSL "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=50" \
    | grep -oE 'https://[^"]*ubuntu[^"]*x64[^"]*\.(zip|tar\.gz)' || true)
  URL=$(echo "$ALL_URLS" | grep -viE '(cuda|vulkan|rocm|sycl|opencl)' | head -1 || true)
  if [ -z "$URL" ]; then
    URL=$(echo "$ALL_URLS" | head -1 || true)
  fi
fi

if [ -z "$URL" ]; then
  echo "找不到预编译二进制，列出最近 release 资产："
  curl -fsSL "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=5" \
    | grep -oE '"browser_download_url": *"[^"]*"' | head -80
  exit 1
fi

echo "下载 llama.cpp: $URL"
curl -L --retry 3 --retry-delay 5 -o /tmp/llama.bin "$URL"

case "$URL" in
  *.zip) unzip -o /tmp/llama.bin -d llama-bin ;;
  *.tar.gz) tar -xzf /tmp/llama.bin -C llama-bin ;;
esac

SERVER=$(find llama-bin -type f -name llama-server | head -1)
if [ -z "$SERVER" ]; then
  echo "没找到 llama-server，目录内容："
  find llama-bin -maxdepth 4 -type f | head -80
  exit 1
fi
chmod +x "$SERVER"
BIN_DIR=$(dirname "$SERVER")
export LD_LIBRARY_PATH="$BIN_DIR:$BIN_DIR/lib:${LD_LIBRARY_PATH:-}"
echo "llama-server: $SERVER"
"$SERVER" --version || true

# 2) 下载 DeepSeek-R1 14B Q4_K_M
mkdir -p models
MODEL_URL="https://huggingface.co/unsloth/DeepSeek-R1-Distill-Qwen-14B-GGUF/resolve/main/DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf"
echo "下载模型: $MODEL_URL"
curl -L --retry 5 --retry-delay 5 -o models/model.gguf "$MODEL_URL"
ls -lh models/model.gguf

# 3) 自动生成前端网页和 CGI 脚本
mkdir -p www/cgi-bin

cat <<'EOF' > www/index.html
<!doctype html>
<html lang="zh">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>DeepSeek-R1 Chat</title>
<style>
body{font-family:system-ui,sans-serif;max-width:820px;margin:0 auto;padding:16px;background:#f5f5f7}
#chat{height:60vh;overflow-y:auto;background:#fff;border-radius:8px;padding:12px;box-shadow:0 1px 3px rgba(0,0,0,.1)}
.msg{padding:8px 12px;border-radius:8px;margin:8px 0;white-space:pre-wrap;word-break:break-word;line-height:1.5}
.user{background:#e3f2fd}.assistant{background:#f0f0f0}
.think{background:#fff8e1;color:#8d6e63;font-size:13px;font-style:italic}
form{display:flex;gap:8px;margin-top:12px}
textarea{flex:1;padding:8px;border-radius:8px;border:1px solid #ccc;font-family:inherit;resize:vertical}
button{padding:8px 20px;border-radius:8px;border:none;background:#1976d2;color:#fff;cursor:pointer;font-size:15px}
button:disabled{background:#aaa}
</style>
</head>
<body>
<h1>DeepSeek-R1 · CGI Chat</h1>
<div id="chat"></div>
<form id="f">
  <textarea id="p" rows="2" placeholder="输入你的问题..." required></textarea>
  <button type="submit" id="btn">发送</button>
</form>
<script>
const chat=document.getElementById('chat'),f=document.getElementById('f'),p=document.getElementById('p'),btn=document.getElementById('btn');
function append(cls,text){const d=document.createElement('div');d.className='msg '+cls;d.textContent=text;chat.appendChild(d);chat.scrollTop=chat.scrollHeight;return d;}
f.addEventListener('submit',async e=>{
  e.preventDefault();const prompt=p.value.trim();if(!prompt)return;
  p.value='';btn.disabled=true;append('user',prompt);
  const pending=append('assistant','思考中…');
  try{
    const r=await fetch('/cgi-bin/chat.py',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({prompt,max_tokens:512})});
    const j=await r.json();pending.remove();
    if(j.error){append('assistant','❌ 错误: '+j.error+(j.detail?'\n'+j.detail:''));return;}
    const msg=j.choices?.[0]?.message||{};
    let reasoning=msg.reasoning_content||'',content=msg.content||'';
    if(!reasoning&&content.includes('<think>')){
      const m=content.match(/<think>([\s\S]*?)<\/think>/);
      if(m){reasoning=m[1].trim();content=content.replace(/<think>[\s\S]*?<\/think>/,'').trim();}
    }
    if(reasoning)append('think','💭 '+reasoning);
    append('assistant',content||'(空回复)');
  }catch(err){pending.textContent='❌ 网络错误: '+err;}
  finally{btn.disabled=false;}
});
p.addEventListener('keydown',e=>{if(e.key==='Enter'&&(e.ctrlKey||e.metaKey))f.requestSubmit();});
</script>
</body>
</html>
EOF

cat <<'EOF' > www/cgi-bin/chat.py
#!/usr/bin/env python3
import json, os, sys, urllib.error, urllib.request
LLAMA_URL = os.environ.get("LLAMA_URL", "http://127.0.0.1:8080/v1/chat/completions")
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

def send_json(obj, status=200):
    data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
    out = sys.stdout.buffer
    out.write(f"Status: {status} OK\r\n".encode())
    out.write(b"Content-Type: application/json; charset=utf-8\r\n")
    out.write(b"Content-Length: " + str(len(data)).encode() + b"\r\n\r\n")
    out.write(data)

def main():
    if os.environ.get("REQUEST_METHOD", "GET") != "POST":
        send_json({"error": "use POST"}, 405); return
    try:
        length = int(os.environ.get("CONTENT_LENGTH") or 0)
        body = sys.stdin.buffer.read(length) if length > 0 else b""
        payload = json.loads(body.decode("utf-8") or "{}")
    except Exception:
        payload = {}
    prompt = (payload.get("prompt") or "").strip()
    if not prompt:
        send_json({"error": "empty prompt"}, 400); return
    max_tokens = int(payload.get("max_tokens") or 512)
    req_body = json.dumps({
        "model": "local",
        "messages": [
            {"role": "system", "content": "You are a helpful assistant. Answer concisely."},
            {"role": "user", "content": prompt}
        ],
        "max_tokens": max_tokens,
        "temperature": 0.6,
        "stream": False
    }).encode("utf-8")
    req = urllib.request.Request(LLAMA_URL, data=req_body, headers={"Content-Type": "application/json"})
    try:
        with opener.open(req, timeout=900) as resp:
            data = resp.read()
        out = sys.stdout.buffer
        out.write(b"Status: 200 OK\r\n")
        out.write(b"Content-Type: application/json; charset=utf-8\r\n")
        out.write(b"Content-Length: " + str(len(data)).encode() + b"\r\n\r\n")
        out.write(data)
    except urllib.error.HTTPError as e:
        send_json({"error": f"llama-server {e.code}", "detail": e.read().decode("utf-8","ignore")}, 502)
    except Exception as e:
        send_json({"error": str(e)}, 502)

if __name__ == "__main__":
    main()
EOF
chmod +x www/cgi-bin/chat.py

# 4) 启动 llama-server
echo "启动 llama-server..."
nohup "$SERVER" -m models/model.gguf --host 127.0.0.1 --port 8080 -c 2048 -t "$(nproc)" \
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

# 5) 启动 busybox httpd（CGI）
echo "启动 busybox httpd..."
nohup busybox httpd -f -p 8000 -h "$PWD/www" > /tmp/httpd.log 2>&1 &
sleep 2
curl -sfI http://127.0.0.1:8000/ >/dev/null && echo "httpd OK"

# 6) 下载 bore 并穿透 8000
BORE_URL=$(curl -fsSL https://api.github.com/repos/ekzhang/bore/releases/latest \
  | grep -oE 'https://[^"]*x86_64-unknown-linux-musl\.tar\.gz' | head -1 || true)
if [ -z "$BORE_URL" ]; then
  BORE_URL="https://github.com/ekzhang/bore/releases/download/v0.5.3/bore-v0.5.3-x86_64-unknown-linux-musl.tar.gz"
fi
echo "下载 bore: $BORE_URL"
curl -L --retry 3 -o /tmp/bore.tar.gz "$BORE_URL"
tar -xzf /tmp/bore.tar.gz -C /tmp
chmod +x /tmp/bore
/tmp/bore --version

echo "=========================================="
echo "下面输出的 bore.pub:PORT 就是公网聊天地址"
echo "=========================================="
exec /tmp/bore local 8000 --to bore.pub
