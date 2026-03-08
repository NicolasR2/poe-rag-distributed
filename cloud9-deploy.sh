#!/usr/bin/env bash
set -euo pipefail

# ╔══════════════════════════════════════════════════════════════════════════╗
# ║  POE-RAG DISTRIBUTED — cloud9-deploy.sh                                ║
# ║  Despliega 3 EC2s: Ollama (t3.xlarge), ChromaDB (t3.small),            ║
# ║  Frontend/Gradio (t3.medium)                                            ║
# ╚══════════════════════════════════════════════════════════════════════════╝

# ── Configuración ────────────────────────────────────────────────────────────
REGION="us-east-1"
INSTANCE_TYPE_OLLAMA="t3.xlarge"
INSTANCE_TYPE_CHROMA="t3.small"
INSTANCE_TYPE_FRONTEND="t3.medium"
VOLUME_SIZE=30
KEY_NAME="poe-rag-distributed-key"
SG_NAME="poe-rag-distributed-sg"
REPO_URL="https://raw.githubusercontent.com/NicolasR2/poe-rag-distributed/main"

LOG_FILE="deployment-distributed-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1

echo "╔══════════════════════════════════════════════════════════╗"
echo "║  POE-RAG DISTRIBUTED — Inicio: $(date)        ║"
echo "╚══════════════════════════════════════════════════════════╝"

# ── Pedir GOOGLE_API_KEY ──────────────────────────────────────────────────────
read -rsp "Ingresa tu GOOGLE_API_KEY: " GOOGLE_API_KEY
echo ""
export GOOGLE_API_KEY
if [ -z "$GOOGLE_API_KEY" ]; then
  echo "ERROR: GOOGLE_API_KEY no puede estar vacía."
  exit 1
fi

# ════════════════════════════════════════════════════════════════════════════
# PASO 1: Validar prerequisitos
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 1: Validando prerequisitos ═══"

if ! command -v aws >/dev/null 2>&1; then
  echo "ERROR: aws CLI no encontrado. Instala la AWS CLI."
  exit 1
fi

AWS_ACCOUNT=$(aws sts get-caller-identity --query Account --output text 2>/dev/null || echo "")
if [ -z "$AWS_ACCOUNT" ]; then
  echo "ERROR: No se puede autenticar con AWS. Configura credenciales."
  exit 1
fi

echo "✓ aws CLI OK | Cuenta: $AWS_ACCOUNT | Región: $REGION"

# ════════════════════════════════════════════════════════════════════════════
# PASO 2: Crear Security Group + reglas
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 2: Creando Security Group ═══"

SG_ID=$(aws ec2 describe-security-groups \
  --region "$REGION" \
  --filters "Name=group-name,Values=$SG_NAME" \
  --query "SecurityGroups[0].GroupId" \
  --output text 2>/dev/null || echo "None")

if [ "$SG_ID" = "None" ] || [ -z "$SG_ID" ]; then
  SG_ID=$(aws ec2 create-security-group \
    --region "$REGION" \
    --group-name "$SG_NAME" \
    --description "POE-RAG Distributed - Ollama, ChromaDB, Frontend" \
    --query "GroupId" \
    --output text)
  echo "✓ Security Group creado: $SG_ID"

  # Puerto 22 (SSH público)
  aws ec2 authorize-security-group-ingress \
    --region "$REGION" \
    --group-id "$SG_ID" \
    --protocol tcp --port 22 --cidr "0.0.0.0/0"

  # Puerto 7860 (Gradio público)
  aws ec2 authorize-security-group-ingress \
    --region "$REGION" \
    --group-id "$SG_ID" \
    --protocol tcp --port 7860 --cidr "0.0.0.0/0"

  # Puerto 8000 (ChromaDB — solo entre instancias del mismo SG)
  aws ec2 authorize-security-group-ingress \
    --region "$REGION" \
    --group-id "$SG_ID" \
    --ip-permissions \
    "IpProtocol=tcp,FromPort=8000,ToPort=8000,UserIdGroupPairs=[{GroupId=$SG_ID}]"

  # Puerto 11434 (Ollama — solo entre instancias del mismo SG)
  aws ec2 authorize-security-group-ingress \
    --region "$REGION" \
    --group-id "$SG_ID" \
    --ip-permissions \
    "IpProtocol=tcp,FromPort=11434,ToPort=11434,UserIdGroupPairs=[{GroupId=$SG_ID}]"

  echo "✓ Reglas de Security Group configuradas."
else
  echo "✓ Security Group ya existe: $SG_ID"
fi

# ════════════════════════════════════════════════════════════════════════════
# PASO 3: Crear Key Pair
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 3: Creando Key Pair ═══"

KEY_FILE="${KEY_NAME}.pem"
if [ -f "$KEY_FILE" ]; then
  echo "✓ Key file $KEY_FILE ya existe, usando la existente."
else
  aws ec2 delete-key-pair --region "$REGION" --key-name "$KEY_NAME" 2>/dev/null || true
  aws ec2 create-key-pair \
    --region "$REGION" \
    --key-name "$KEY_NAME" \
    --query "KeyMaterial" \
    --output text > "$KEY_FILE"
  chmod 400 "$KEY_FILE"
  echo "✓ Key Pair creada: $KEY_FILE"
fi

# ════════════════════════════════════════════════════════════════════════════
# PASO 4: Resolver AMI Ubuntu 22.04 más reciente
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 4: Resolviendo AMI Ubuntu 22.04 ═══"

AMI_ID=$(aws ec2 describe-images \
  --region "$REGION" \
  --owners 099720109477 \
  --filters \
    "Name=name,Values=ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*" \
    "Name=state,Values=available" \
  --query "sort_by(Images, &CreationDate)[-1].ImageId" \
  --output text)

echo "✓ AMI: $AMI_ID"

# ════════════════════════════════════════════════════════════════════════════
# PASO 5: Lanzar EC2 Ollama
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 5: Lanzando EC2 Ollama ($INSTANCE_TYPE_OLLAMA) ═══"

OLLAMA_INSTANCE_ID=$(aws ec2 run-instances \
  --region "$REGION" \
  --image-id "$AMI_ID" \
  --instance-type "$INSTANCE_TYPE_OLLAMA" \
  --key-name "$KEY_NAME" \
  --security-group-ids "$SG_ID" \
  --block-device-mappings "[{\"DeviceName\":\"/dev/sda1\",\"Ebs\":{\"VolumeSize\":$VOLUME_SIZE,\"DeleteOnTermination\":true}}]" \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=poe-rag-ollama}]" \
  --query "Instances[0].InstanceId" \
  --output text)

echo "✓ EC2 Ollama lanzada: $OLLAMA_INSTANCE_ID"

# ════════════════════════════════════════════════════════════════════════════
# PASO 6: Lanzar EC2 ChromaDB
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 6: Lanzando EC2 ChromaDB ($INSTANCE_TYPE_CHROMA) ═══"

CHROMA_INSTANCE_ID=$(aws ec2 run-instances \
  --region "$REGION" \
  --image-id "$AMI_ID" \
  --instance-type "$INSTANCE_TYPE_CHROMA" \
  --key-name "$KEY_NAME" \
  --security-group-ids "$SG_ID" \
  --block-device-mappings "[{\"DeviceName\":\"/dev/sda1\",\"Ebs\":{\"VolumeSize\":20,\"DeleteOnTermination\":true}}]" \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=poe-rag-chroma}]" \
  --query "Instances[0].InstanceId" \
  --output text)

echo "✓ EC2 ChromaDB lanzada: $CHROMA_INSTANCE_ID"

# ════════════════════════════════════════════════════════════════════════════
# PASO 7: Esperar estado=running y obtener IPs privadas
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 7: Esperando que Ollama y ChromaDB estén running ═══"

echo "  Esperando EC2 Ollama..."
aws ec2 wait instance-running --region "$REGION" --instance-ids "$OLLAMA_INSTANCE_ID"
OLLAMA_PRIVATE_IP=$(aws ec2 describe-instances \
  --region "$REGION" \
  --instance-ids "$OLLAMA_INSTANCE_ID" \
  --query "Reservations[0].Instances[0].PrivateIpAddress" \
  --output text)
OLLAMA_PUBLIC_IP=$(aws ec2 describe-instances \
  --region "$REGION" \
  --instance-ids "$OLLAMA_INSTANCE_ID" \
  --query "Reservations[0].Instances[0].PublicIpAddress" \
  --output text)

echo "  Esperando EC2 ChromaDB..."
aws ec2 wait instance-running --region "$REGION" --instance-ids "$CHROMA_INSTANCE_ID"
CHROMA_PRIVATE_IP=$(aws ec2 describe-instances \
  --region "$REGION" \
  --instance-ids "$CHROMA_INSTANCE_ID" \
  --query "Reservations[0].Instances[0].PrivateIpAddress" \
  --output text)
CHROMA_PUBLIC_IP=$(aws ec2 describe-instances \
  --region "$REGION" \
  --instance-ids "$CHROMA_INSTANCE_ID" \
  --query "Reservations[0].Instances[0].PublicIpAddress" \
  --output text)

echo "✓ Ollama   — privada: $OLLAMA_PRIVATE_IP  | pública: $OLLAMA_PUBLIC_IP"
echo "✓ ChromaDB — privada: $CHROMA_PRIVATE_IP  | pública: $CHROMA_PUBLIC_IP"

# ════════════════════════════════════════════════════════════════════════════
# PASO 8: Lanzar EC2 Frontend y esperar SSH
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 8: Lanzando EC2 Frontend ($INSTANCE_TYPE_FRONTEND) ═══"

FRONTEND_INSTANCE_ID=$(aws ec2 run-instances \
  --region "$REGION" \
  --image-id "$AMI_ID" \
  --instance-type "$INSTANCE_TYPE_FRONTEND" \
  --key-name "$KEY_NAME" \
  --security-group-ids "$SG_ID" \
  --block-device-mappings "[{\"DeviceName\":\"/dev/sda1\",\"Ebs\":{\"VolumeSize\":$VOLUME_SIZE,\"DeleteOnTermination\":true}}]" \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=poe-rag-frontend}]" \
  --query "Instances[0].InstanceId" \
  --output text)

aws ec2 wait instance-running --region "$REGION" --instance-ids "$FRONTEND_INSTANCE_ID"
FRONTEND_PUBLIC_IP=$(aws ec2 describe-instances \
  --region "$REGION" \
  --instance-ids "$FRONTEND_INSTANCE_ID" \
  --query "Reservations[0].Instances[0].PublicIpAddress" \
  --output text)

echo "✓ EC2 Frontend lanzada: $FRONTEND_INSTANCE_ID | pública: $FRONTEND_PUBLIC_IP"

echo "  Esperando SSH disponible en Frontend..."
for i in $(seq 1 30); do
  if ssh -o StrictHostKeyChecking=no -o ConnectTimeout=5 -i "$KEY_FILE" \
      ubuntu@"$FRONTEND_PUBLIC_IP" "echo ok" >/dev/null 2>&1; then
    echo "✓ SSH disponible en Frontend."
    break
  fi
  echo "  Intento $i/30..."
  sleep 10
done

# ════════════════════════════════════════════════════════════════════════════
# PASO 9: Construir .env con IPs reales y enviarlo al Frontend
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 9: Enviando .env al Frontend ═══"

ssh -o StrictHostKeyChecking=no -i "$KEY_FILE" ubuntu@"$FRONTEND_PUBLIC_IP" \
  "cat > /home/ubuntu/poe_rag_env" << ENVEOF
GOOGLE_API_KEY=${GOOGLE_API_KEY}
GEMINI_MODEL=gemma-3-27b-it
CHROMA_HOST=${CHROMA_PRIVATE_IP}
CHROMA_PORT=8000
CHROMA_COLLECTION_NAME=poe_rag
OLLAMA_EMBED_BASE_URL=http://${OLLAMA_PRIVATE_IP}:11434
OLLAMA_EMBED_MODEL=embeddinggemma:latest
OLLAMA_RERANK_BASE_URL=http://${OLLAMA_PRIVATE_IP}:11434
OLLAMA_RERANK_MODEL=llama3.2:3b
RAGAS_LLM_DELAY=20.0
RATE_LIMIT_SECONDS=20.0
ENVEOF

echo "✓ .env enviado al Frontend."

# ════════════════════════════════════════════════════════════════════════════
# PASO 10: Lanzar install-ollama.sh e install-chroma.sh en paralelo
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 10: Iniciando Ollama y ChromaDB en paralelo ═══"

ssh -o StrictHostKeyChecking=no -i "$KEY_FILE" ubuntu@"$OLLAMA_PUBLIC_IP" \
  "curl -fsSL '${REPO_URL}/install-ollama.sh' -o /home/ubuntu/install-ollama.sh && \
   chmod +x /home/ubuntu/install-ollama.sh && \
   nohup /home/ubuntu/install-ollama.sh > /home/ubuntu/install-ollama.log 2>&1 &"

ssh -o StrictHostKeyChecking=no -i "$KEY_FILE" ubuntu@"$CHROMA_PUBLIC_IP" \
  "curl -fsSL '${REPO_URL}/install-chroma.sh' -o /home/ubuntu/install-chroma.sh && \
   chmod +x /home/ubuntu/install-chroma.sh && \
   nohup /home/ubuntu/install-chroma.sh > /home/ubuntu/install-chroma.log 2>&1 &"

echo "✓ Scripts Ollama y ChromaDB iniciados en background."

# ════════════════════════════════════════════════════════════════════════════
# PASO 11: Esperar Ollama listo + modelos descargados (poll via SSH)
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 11: Esperando Ollama listo con modelos descargados ═══"
echo "  (puede tardar 20-25 minutos para embeddinggemma)"

OLLAMA_READY=false
for i in $(seq 1 60); do
  EMBED_OK=$(ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 -i "$KEY_FILE" \
    ubuntu@"$OLLAMA_PUBLIC_IP" \
    "sudo docker exec ollama ollama list 2>/dev/null | grep -c embeddinggemma || echo 0" 2>/dev/null || echo "0")
  RERANK_OK=$(ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 -i "$KEY_FILE" \
    ubuntu@"$OLLAMA_PUBLIC_IP" \
    "sudo docker exec ollama ollama list 2>/dev/null | grep -c llama3.2 || echo 0" 2>/dev/null || echo "0")

  if [ "$EMBED_OK" -gt 0 ] && [ "$RERANK_OK" -gt 0 ]; then
    OLLAMA_READY=true
    echo "✓ Ollama listo con ambos modelos (intento $i)."
    break
  fi
  echo "  Intento $i/60 — embed=$EMBED_OK rerank=$RERANK_OK (esperando 30s)..."
  sleep 30
done

if [ "$OLLAMA_READY" != "true" ]; then
  echo "ERROR: Ollama no completó la descarga en 30 minutos."
  echo "  Ver logs: ssh -i $KEY_FILE ubuntu@$OLLAMA_PUBLIC_IP 'tail -50 /home/ubuntu/install-ollama.log'"
  exit 1
fi

# ════════════════════════════════════════════════════════════════════════════
# PASO 12: Lanzar install-frontend.sh en Frontend EC2
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "═══ PASO 12: Iniciando install-frontend.sh en Frontend ═══"

ssh -o StrictHostKeyChecking=no -i "$KEY_FILE" ubuntu@"$FRONTEND_PUBLIC_IP" \
  "curl -fsSL '${REPO_URL}/install-frontend.sh' -o /home/ubuntu/install-frontend.sh && \
   chmod +x /home/ubuntu/install-frontend.sh && \
   nohup /home/ubuntu/install-frontend.sh > /home/ubuntu/install-frontend.log 2>&1 &"

echo "✓ install-frontend.sh iniciado en background."

# ════════════════════════════════════════════════════════════════════════════
# PASO 13: Resumen final
# ════════════════════════════════════════════════════════════════════════════
echo ""
echo "╔══════════════════════════════════════════════════════════════════════════╗"
echo "║                         DESPLIEGUE INICIADO                            ║"
echo "╠══════════════════════════════════════════════════════════════════════════╣"
printf "║  EC2 Ollama   (%-10s)                                             ║\n" "$INSTANCE_TYPE_OLLAMA"
printf "║    Privada:  %-15s  Pública: %-15s               ║\n" "$OLLAMA_PRIVATE_IP" "$OLLAMA_PUBLIC_IP"
echo "╠══════════════════════════════════════════════════════════════════════════╣"
printf "║  EC2 ChromaDB (%-10s)                                             ║\n" "$INSTANCE_TYPE_CHROMA"
printf "║    Privada:  %-15s  Pública: %-15s               ║\n" "$CHROMA_PRIVATE_IP" "$CHROMA_PUBLIC_IP"
echo "╠══════════════════════════════════════════════════════════════════════════╣"
printf "║  EC2 Frontend (%-10s)                                             ║\n" "$INSTANCE_TYPE_FRONTEND"
printf "║    Pública:  %-15s                                              ║\n" "$FRONTEND_PUBLIC_IP"
printf "║    Gradio:   http://%-15s:7860  (listo en ~25 min)          ║\n" "$FRONTEND_PUBLIC_IP"
echo "╠══════════════════════════════════════════════════════════════════════════╣"
echo "║  Comandos SSH:"
printf "║    Ollama:   ssh -i %s ubuntu@%s\n" "$KEY_FILE" "$OLLAMA_PUBLIC_IP"
printf "║    ChromaDB: ssh -i %s ubuntu@%s\n" "$KEY_FILE" "$CHROMA_PUBLIC_IP"
printf "║    Frontend: ssh -i %s ubuntu@%s\n" "$KEY_FILE" "$FRONTEND_PUBLIC_IP"
echo "╠══════════════════════════════════════════════════════════════════════════╣"
echo "║  Logs (desde cada EC2 via SSH):"
echo "║    tail -f /home/ubuntu/install-ollama.log"
echo "║    tail -f /home/ubuntu/install-chroma.log"
echo "║    tail -f /home/ubuntu/install-frontend.log"
echo "╠══════════════════════════════════════════════════════════════════════════╣"
echo "║  Cleanup:"
printf "║    aws ec2 terminate-instances --region %s \\\\\n" "$REGION"
printf "║      --instance-ids %s %s %s\n" "$OLLAMA_INSTANCE_ID" "$CHROMA_INSTANCE_ID" "$FRONTEND_INSTANCE_ID"
echo "╚══════════════════════════════════════════════════════════════════════════╝"
