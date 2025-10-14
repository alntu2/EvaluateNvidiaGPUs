#!/bin/bash
set -e

echo "=== [1/8] 檢查 NVIDIA 驅動與 GPU ==="
if ! command -v nvidia-smi &>/dev/null; then
  echo "❌ 錯誤：未安裝 NVIDIA 驅動或未設定 GPU 環境"
  exit 1
fi

nvidia-smi

echo "=== [2/8] 檢查 Docker 與 nvidia-container-toolkit ==="
if ! command -v docker &>/dev/null; then
  echo "❌ 未安裝 docker，請先安裝"
  exit 1
fi

if ! docker info | grep -q "Runtimes:.*nvidia"; then
  echo "⚠️ 注意：Docker 未啟用 NVIDIA runtime，請確認已安裝 nvidia-container-toolkit"
fi

echo "=== [3/8] 確認離線包檔案存在 ==="
for f in ollama_docker_image.tar ollama_models_llama33.tar.gz SHA256SUMS; do
  if [ ! -f "$f" ]; then
    echo "❌ 缺少檔案：$f"
    exit 1
  fi
done

echo "=== [4/8] 驗證 SHA256 校驗碼 ==="
sha256sum -c SHA256SUMS

echo "=== [5/8] 匯入 Docker 映像 ==="
docker load -i ollama_docker_image.tar

echo "=== [6/8] 匯入模型資料 ==="
mkdir -p ~/.ollama
tar xzf ollama_models_llama33.tar.gz -C ~/

echo "=== [7/8] 啟動 Ollama 容器 (GPU 模式) ==="
docker run -d --gpus all \
  -v ~/.ollama:/root/.ollama \
  -p 11434:11434 \
  --restart unless-stopped \
  --name ollama \
  ollama/ollama:latest

echo "=== [8/8] 確認容器與 GPU 狀態 ==="
sleep 5
docker ps | grep ollama
docker logs ollama | tail -n 10

echo ""
echo "✅ 離線 Ollama (Llama 3.3) 已啟動完成！"
echo "可用以下命令測試："
echo 'curl http://localhost:11434/api/generate -d \'{"model":"llama3.3","prompt":"Hello"}\''

