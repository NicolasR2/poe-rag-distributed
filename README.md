# POE-RAG Distributed

Despliegue distribuido de [POE-RAG](https://github.com/jpospinalo/poe_rag) — un sistema de Retrieval-Augmented Generation basado en los textos de Edgar Allan Poe — sobre **3 EC2s especializadas** en AWS.

> El repositorio de la aplicación es independiente y vive en [jpospinalo/poe_rag](https://github.com/jpospinalo/poe_rag). Este repo solo contiene los scripts de infraestructura.

---

## Arquitectura

```
                        ┌─────────────────┐
                        │  Cloud9 / local │
                        └────────┬────────┘
                                 │ ./cloud9-deploy.sh
               ┌─────────────────┼─────────────────┐
               ▼                 ▼                 ▼
    ┌───────────────────┐ ┌────────────────┐ ┌──────────────────┐
    │  EC2 Ollama       │ │  EC2 ChromaDB  │ │  EC2 Frontend    │
    │  t3.xlarge        │ │  t3.small      │ │  t3.medium       │
    │  puerto :11434    │ │  puerto :8000  │ │  puerto :7860    │
    │─────────────────  │ │──────────────  │ │────────────────  │
    │  embeddinggemma   │ │  ChromaDB      │ │  Pipeline RAG    │
    │  llama3.2:3b      │ │  v1.3.5        │ │  Gradio UI       │
    └─────────┬─────────┘ └───────┬────────┘ └────────┬─────────┘
              │                   │                   │
              └───────────────────┴─── IPs privadas ──┘
```

Los puertos `:8000` (ChromaDB) y `:11434` (Ollama) son accesibles **solo entre EC2s del mismo Security Group** (self-referencing rules). El puerto `:7860` (Gradio) es público.

---

## Prerequisitos

- AWS Cloud9 o cualquier entorno con `aws` CLI configurado
- Una `GOOGLE_API_KEY` de [Google AI Studio](https://aistudio.google.com/) (necesaria para Gemini)
- Permisos IAM: `ec2:*` en la región destino

---

## Uso rápido

```bash
chmod +x cloud9-deploy.sh
./cloud9-deploy.sh
```

El script pedirá tu `GOOGLE_API_KEY` de forma interactiva al inicio, luego automatiza los 13 pasos del despliegue.

---

## Timeline estimado

| Tiempo | Evento |
|--------|--------|
| 0–5 min | Infraestructura creada: SG, Key Pair, 3 EC2s |
| 5–10 min | ChromaDB listo |
| 5–25 min | Ollama descargando modelos (`embeddinggemma`, `llama3.2:3b`) |
| 25 min | Frontend inicia pipeline |
| 25–50 min | Pipeline de datos + Gradio arrancando |
| ~50 min | `http://<FRONTEND-IP>:7860` disponible |

---

## Variables de configuración

Edita las variables al inicio de `cloud9-deploy.sh`:

| Variable | Default | Descripción |
|----------|---------|-------------|
| `REGION` | `us-east-1` | Región AWS |
| `INSTANCE_TYPE_OLLAMA` | `t3.xlarge` | EC2 para Ollama (modelos pesados) |
| `INSTANCE_TYPE_CHROMA` | `t3.small` | EC2 para ChromaDB (ligero) |
| `INSTANCE_TYPE_FRONTEND` | `t3.medium` | EC2 para pipeline + Gradio |
| `VOLUME_SIZE` | `30` GB | Disco Ollama y Frontend |

---

## Monitorear progreso

Desde Cloud9, abre SSH a cada EC2 y sigue los logs en tiempo real:

```bash
# EC2 Ollama
ssh -i poe-rag-distributed-key.pem ubuntu@<OLLAMA-PUBLIC-IP> \
  "tail -f /home/ubuntu/install-ollama.log"

# EC2 ChromaDB
ssh -i poe-rag-distributed-key.pem ubuntu@<CHROMA-PUBLIC-IP> \
  "tail -f /home/ubuntu/install-chroma.log"

# EC2 Frontend
ssh -i poe-rag-distributed-key.pem ubuntu@<FRONTEND-PUBLIC-IP> \
  "tail -f /home/ubuntu/install-frontend.log"
```

---

## Verificación manual

Desde la EC2 Frontend, verifica conectividad interna:

```bash
# ChromaDB heartbeat (IP privada de Chroma)
curl http://<CHROMA-PRIVATE-IP>:8000/api/v1/heartbeat

# Ollama tags (IP privada de Ollama)
curl http://<OLLAMA-PRIVATE-IP>:11434/api/tags

# Contenedores corriendo en cada EC2
docker ps
```

---

## Cleanup

El resumen final de `cloud9-deploy.sh` imprime el comando exacto con los IDs reales:

```bash
aws ec2 terminate-instances --region us-east-1 \
  --instance-ids <OLLAMA-ID> <CHROMA-ID> <FRONTEND-ID>
```

---

## Archivos

| Archivo | Descripción |
|---------|-------------|
| `cloud9-deploy.sh` | Script principal — 13 pasos, crea toda la infraestructura |
| `install-ollama.sh` | Docker + Ollama + `embeddinggemma` + `llama3.2:3b` |
| `install-chroma.sh` | Docker + ChromaDB v1.3.5 con persistencia |
| `install-frontend.sh` | Clona la app, espera servicios, corre pipeline, lanza Gradio |
| `.env.example` | Plantilla de variables (IPs se inyectan dinámicamente) |

---

## Cómo funciona el `.env`

El `.env` **no se sube al repositorio** (está en `.gitignore`). `cloud9-deploy.sh` lo construye dinámicamente con las IPs privadas reales de Ollama y ChromaDB, y lo envía a la EC2 Frontend por SSH justo antes de lanzar `install-frontend.sh`.

```bash
# Ejemplo de .env generado automáticamente
CHROMA_HOST=10.0.1.45          # IP privada de la EC2 ChromaDB
OLLAMA_EMBED_BASE_URL=http://10.0.1.23:11434  # IP privada de la EC2 Ollama
...
```

---

## Repositorio de la aplicación

El código de la app no está aquí — vive en:
👉 [github.com/jpospinalo/poe_rag](https://github.com/jpospinalo/poe_rag)
