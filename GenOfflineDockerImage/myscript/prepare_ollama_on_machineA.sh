#!/bin/bash

set -e

echo "🟢 Step 1: Pulling Ollama Docker image..."
if ! docker pull ollama/ollama:latest; then
  echo "❌ Error: Failed to pull Ollama image." >&2
  exit 1
fi

echo "🟢 Step 2: Starting temporary Ollama server container..."
docker rm -f ollama-tmp-server >/dev/null 2>&1 || true
docker run -d --name ollama-tmp-server \
  -v $HOME/.ollama:/root/.ollama \
  ollama/ollama:latest serve

echo "⏳ Waiting for Ollama server to be ready..."
for i in {1..30}; do
  if docker logs ollama-tmp-server 2>&1 | grep -q 'Listening on .*11434'; then
    echo "✅ Ollama server is up (via logs)."
    break
  fi
  sleep 1
done

# 最後再檢查一次 logs
if ! docker logs ollama-tmp-server 2>&1 | grep -q 'Listening on .*11434'; then
  echo "❌ Error: Ollama server did not respond after waiting." >&2
  docker logs ollama-tmp-server
  exit 2
fi

echo "🟢 Step 3: Pulling llama3.3 model..."
if ! docker exec ollama-tmp-server ollama pull llama3.3; then
  echo "❌ Error: Failed to pull llama3.3 model." >&2
  docker logs ollama-tmp-server
  exit 3
fi

MODEL_PATH="$HOME/.ollama/models"
if [ ! -d "$MODEL_PATH" ]; then
  echo "❌ Error: Model directory '$MODEL_PATH' not found." >&2
  exit 4
fi

BLOB_COUNT=$(find "$MODEL_PATH" -type f | wc -l)
if [ "$BLOB_COUNT" -eq 0 ]; then
  echo "❌ Error: Model files are missing in $MODEL_PATH." >&2
  exit 5
fi

echo "✅ Model files verified: $BLOB_COUNT files found."

echo "🟢 Step 4: Saving Docker image to ollama_latest.tar..."
if ! docker save -o ollama_latest.tar ollama/ollama:latest; then
  echo "❌ Error: Failed to save Docker image." >&2
  exit 6
fi

echo "🟢 Step 5: Archiving model files to ollama_models.tar.gz..."
if ! tar -czvf ollama_models.tar.gz -C "$HOME/.ollama" models; then
  echo "❌ Error: Failed to archive model files." >&2
  exit 7
fi

echo "🧹 Cleaning up temporary container..."
docker stop ollama-tmp-server >/dev/null
docker rm ollama-tmp-server >/dev/null

echo
echo "🎉 All tasks completed successfully."
echo "🧳 Transfer these files to the GPU machine (Machine B):"
echo "    ✅ ollama_latest.tar"
echo "    ✅ ollama_models.tar.gz"
echo
echo "🔐 Optional: Run 'sha256sum' on both files for verification after transfer."

