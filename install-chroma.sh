#!/usr/bin/env bash
set -euo pipefail

LOG_FILE="/home/ubuntu/install-chroma.log"
exec > >(tee -a "$LOG_FILE") 2>&1

CHROMA_VERSION="1.3.5"
CHROMA_PORT=8000
CHROMA_DATA_DIR="/opt/chroma-data"

echo "=== [$(date)] Iniciando install-chroma.sh ==="

# ── Paso 1: Dependencias del sistema ────────────────────────────────────────
echo "[1/4] Instalando dependencias del sistema..."
sudo apt-get update -qq
sudo apt-get install -y curl docker.io

sudo systemctl enable --now docker
sudo usermod -aG docker ubuntu

echo "[1/4] Docker instalado."

# ── Paso 2: Crear directorio de datos persistente ───────────────────────────
echo "[2/4] Creando directorio de datos en $CHROMA_DATA_DIR..."
sudo mkdir -p "$CHROMA_DATA_DIR"
sudo chown ubuntu:ubuntu "$CHROMA_DATA_DIR"
echo "[2/4] Directorio listo."

# ── Paso 3: Lanzar contenedor ChromaDB ──────────────────────────────────────
echo "[3/4] Lanzando ChromaDB v${CHROMA_VERSION} en puerto $CHROMA_PORT..."
sudo docker run -d \
  --name chromadb \
  --restart unless-stopped \
  -p "${CHROMA_PORT}:8000" \
  -v "${CHROMA_DATA_DIR}:/chroma/chroma" \
  -e IS_PERSISTENT=TRUE \
  chromadb/chroma:${CHROMA_VERSION}

echo "[3/4] Contenedor ChromaDB lanzado."

# ── Paso 4: Verificar heartbeat ─────────────────────────────────────────────
echo "[4/4] Verificando ChromaDB heartbeat..."
for i in $(seq 1 20); do
  STATUS=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:${CHROMA_PORT}/api/v1/heartbeat" 2>/dev/null || echo "000")
  if [ "$STATUS" = "200" ]; then
    echo "[4/4] ChromaDB respondiendo en puerto $CHROMA_PORT."
    break
  fi
  echo "  Esperando ChromaDB (intento $i/20, status=$STATUS)..."
  sleep 5
done

if [ "$STATUS" != "200" ]; then
  echo "ERROR: ChromaDB no respondió después de 100 segundos."
  sudo docker logs chromadb
  exit 1
fi

echo "=== [$(date)] install-chroma.sh COMPLETADO ==="
