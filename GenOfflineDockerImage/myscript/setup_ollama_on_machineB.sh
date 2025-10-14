#!/bin/bash

set -e

# === Step 0: Check required files ===
echo "📦 Checking required files..."
if [ ! -f "ollama_latest.tar" ]; then
  echo "❌ Error: ollama_latest.tar not found."
  exit 1
fi

if [ ! -f "ollama_models.tar.gz" ]; then
  echo "❌ Error: ollama_models.tar.gz not found."
  exit 2
fi

# === Step 1: Load Docker image ===
echo "📦 Loading Ollama Docker image from ollama_latest.tar..."
if ! docker load -i ollama_latest.tar; then
  echo "❌ Error: Failed to load Docker image."
  exit 3
fi

# === Step 2: Extract models ===
echo "📁 Extracting model files to ~/.ollama ..."
mkdir -p ~/.ollama
if ! tar -xzvf ollama_models.tar.gz -C ~/.ollama; then
  echo "❌ Error: Failed to extract model files."
  exit 4
fi

# === Step 3: Start Ollama container with GPU ===
echo "🚀 Starting Ollama server container with GPU support..."
docker rm -f ollama-server >/dev/null 2>&1 || true
docker run -d \
  --gpus all \
  -v ~/.ollama:/root/.ollama \
  -p 11434:11434 \
  --name ollama-server \
  --restart unless-stopped \
  ollama/ollama:latest serve

# === Step 4: Wait for the server to be ready ===
echo "⏳ Waiting for Ollama server to become ready..."
for i in {1..30}; do
  if docker logs ollama-server 2>&1 | grep -q 'Listening on .*11434'; then
    echo "✅ Ollama server is up and running."
    break
  fi
  sleep 1
done

if ! docker logs ollama-server 2>&1 | grep -q 'Listening on .*11434'; then
  echo "❌ Error: Ollama server did not start properly."
  docker logs ollama-server
  exit 5
fi

# === Step 5: Verify the model is loaded ===
echo "🔍 Verifying if model 'llama3.3' is available..."
if docker exec ollama-server ollama list | grep -q 'llama3.3'; then
  echo "✅ Model 'llama3.3' is loaded and ready."
else
  echo "❌ Error: Model 'llama3.3' not found inside the container."
  docker exec ollama-server ollama list
  exit 6
fi

echo
echo "🎉 All done! Ollama server is running with GPU and model 'llama3.3' is ready."
echo "🔗 You can test it with:"
echo "    curl http://localhost:11434"
echo

