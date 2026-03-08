#!/usr/bin/env bash
set -euo pipefail

LOG_FILE="/home/ubuntu/install-ollama.log"
exec > >(tee -a "$LOG_FILE") 2>&1

OLLAMA_EMBED_MODEL="embeddinggemma:latest"
OLLAMA_RERANK_MODEL="llama3.2:3b"

echo "=== [$(date)] Iniciando install-ollama.sh ==="

# ── Paso 1: Dependencias del sistema ────────────────────────────────────────
echo "[1/6] Instalando dependencias del sistema..."
sudo apt-get update -qq
sudo apt-get install -y curl docker.io

sudo systemctl enable --now docker
sudo usermod -aG docker ubuntu

echo "[1/6] Docker instalado."

# ── Paso 2: Lanzar contenedor Ollama ────────────────────────────────────────
echo "[2/6] Lanzando contenedor Ollama en puerto 11434..."
sudo docker run -d \
  --name ollama \
  --restart unless-stopped \
  -p 11434:11434 \
  -v ollama_data:/root/.ollama \
  ollama/ollama:latest

echo "[2/6] Contenedor Ollama lanzado."

# ── Paso 3: Esperar daemon Ollama listo ─────────────────────────────────────
echo "[3/6] Esperando que Ollama daemon esté listo..."
for i in $(seq 1 30); do
  if sudo docker exec ollama ollama list >/dev/null 2>&1; then
    echo "[3/6] Ollama daemon listo."
    break
  fi
  echo "  Intento $i/30..."
  sleep 5
done

# ── Paso 4: Pull embeddinggemma ─────────────────────────────────────────────
echo "[4/6] Descargando modelo $OLLAMA_EMBED_MODEL (puede tardar 10-15 min)..."
sudo docker exec ollama ollama pull "$OLLAMA_EMBED_MODEL"
echo "[4/6] Modelo $OLLAMA_EMBED_MODEL descargado."

# ── Paso 5: Pull llama3.2:3b (reranker) ─────────────────────────────────────
echo "[5/6] Descargando modelo $OLLAMA_RERANK_MODEL..."
sudo docker exec ollama ollama pull "$OLLAMA_RERANK_MODEL"
echo "[5/6] Modelo $OLLAMA_RERANK_MODEL descargado."

# ── Paso 6: Verificar ambos modelos ─────────────────────────────────────────
echo "[6/6] Verificando modelos instalados..."
sudo docker exec ollama ollama list
echo "[6/6] Verificación completada."

echo "=== [$(date)] install-ollama.sh COMPLETADO ==="
