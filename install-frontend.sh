#!/usr/bin/env bash
set -euo pipefail

LOG_FILE="/home/ubuntu/install-frontend.log"
exec > >(tee -a "$LOG_FILE") 2>&1

REPO_URL="https://github.com/jpospinalo/poe_rag.git"
ENV_FILE="/home/ubuntu/poe_rag_env"
REPO_DIR="/home/ubuntu/poe_rag"

echo "=== [$(date)] Iniciando install-frontend.sh ==="

# ── Paso 1: Dependencias del sistema ────────────────────────────────────────
echo "[1/7] Instalando dependencias del sistema..."
sudo apt-get update -qq
sudo apt-get install -y python3 python3-pip python3-venv git curl build-essential

echo "[1/7] Dependencias instaladas."

# ── Paso 2: Clonar repositorio poe_rag ──────────────────────────────────────
echo "[2/7] Clonando $REPO_URL..."
git clone "$REPO_URL" "$REPO_DIR"
echo "[2/7] Repositorio clonado en $REPO_DIR."

# ── Paso 3: Cargar .env ─────────────────────────────────────────────────────
echo "[3/7] Cargando variables de entorno desde $ENV_FILE..."
if [ ! -f "$ENV_FILE" ]; then
  echo "ERROR: No se encontró $ENV_FILE. ¿cloud9-deploy.sh lo copió?"
  exit 1
fi

set -a
source "$ENV_FILE"
set +a

# Copiar .env al directorio del proyecto
cp "$ENV_FILE" "$REPO_DIR/.env"
echo "[3/7] Variables cargadas."

# ── Paso 4: Crear venv e instalar dependencias ──────────────────────────────
echo "[4/7] Creando entorno virtual e instalando dependencias..."
cd "$REPO_DIR"
python3 -m venv .venv
source .venv/bin/activate
pip install --quiet --upgrade pip
pip install --quiet -r requirements.txt
echo "[4/7] Dependencias Python instaladas."

# ── Paso 5: Esperar ChromaDB disponible ─────────────────────────────────────
echo "[5/7] Esperando ChromaDB en http://${CHROMA_HOST}:${CHROMA_PORT}/api/v1/heartbeat..."
for i in $(seq 1 60); do
  STATUS=$(curl -s -o /dev/null -w "%{http_code}" "http://${CHROMA_HOST}:${CHROMA_PORT}/api/v1/heartbeat" 2>/dev/null || echo "000")
  if [ "$STATUS" = "200" ]; then
    echo "[5/7] ChromaDB disponible."
    break
  fi
  echo "  Intento $i/60 (status=$STATUS)..."
  sleep 10
done

if [ "$STATUS" != "200" ]; then
  echo "ERROR: ChromaDB no disponible después de 10 minutos."
  exit 1
fi

# ── Paso 6: Esperar Ollama disponible ───────────────────────────────────────
echo "[6/7] Esperando Ollama en ${OLLAMA_EMBED_BASE_URL}/api/tags..."
for i in $(seq 1 60); do
  STATUS=$(curl -s -o /dev/null -w "%{http_code}" "${OLLAMA_EMBED_BASE_URL}/api/tags" 2>/dev/null || echo "000")
  if [ "$STATUS" = "200" ]; then
    echo "[6/7] Ollama disponible."
    break
  fi
  echo "  Intento $i/60 (status=$STATUS)..."
  sleep 10
done

if [ "$STATUS" != "200" ]; then
  echo "ERROR: Ollama no disponible después de 10 minutos."
  exit 1
fi

# ── Paso 7: Ejecutar pipeline y lanzar Gradio ───────────────────────────────
echo "[7/7] Ejecutando pipeline de datos..."
cd "$REPO_DIR"
source .venv/bin/activate
set -a && source .env && set +a

echo "  [7a] Paso 1: Ingesta de PDFs..."
python -m src.ingest.loaders

echo "  [7b] Paso 2: Chunking..."
python -m src.ingest.spliter

echo "  [7c] Paso 3: Enriquecimiento con Gemini..."
python -m src.ingest.enrich

echo "  [7d] Paso 4: Cargando en ChromaDB..."
python -m src.backend.vectorstore

echo "  [7e] Paso 5: Lanzando Gradio en puerto 7860..."
python -m src.frontend.gradio_app

echo "=== [$(date)] install-frontend.sh COMPLETADO ==="
