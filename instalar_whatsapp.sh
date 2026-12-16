#!/usr/bin/env bash
# =============================================================================
#  Máquina micro-whatsapp (Oracle Always Free, 1 GB) - Consultório Dra. Maria Regina
#  Instala: Evolution API (WhatsApp) + PostgreSQL + Redis, em Docker.
#  A porta 8080 fica aberta só para a rede interna da Oracle (a micro-n8n entra por ela).
#  Uso: bash instalar_whatsapp.sh <subdominio-duckdns> <faixa-da-rede-interna>
#       ex.: bash instalar_whatsapp.sh consultoriomrb 10.0.0.0/16
#  Nenhuma senha é mostrada na tela: tudo fica em /opt/consultorio/.env (só nesta máquina).
# =============================================================================
set -euo pipefail
PASTA=/opt/consultorio
export DEBIAN_FRONTEND=noninteractive

memoria_extra() {  # máquina de 1 GB: memória extra em disco (swap)
  if ! sudo swapon --show | grep -q /swapfile; then
    sudo fallocate -l "$1" /swapfile
    sudo chmod 600 /swapfile
    sudo mkswap /swapfile >/dev/null
    sudo swapon /swapfile
    grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
  fi
  echo 'vm.swappiness=60' | sudo tee /etc/sysctl.d/99-swap.conf >/dev/null
  sudo sysctl -p /etc/sysctl.d/99-swap.conf >/dev/null
}

docker_e_firewall() {  # $1 = lista de regras "porta:origem"
  echo "iptables-persistent iptables-persistent/autosave_v4 boolean true" | sudo debconf-set-selections
  echo "iptables-persistent iptables-persistent/autosave_v6 boolean true" | sudo debconf-set-selections
  sudo apt-get update -y
  sudo -E apt-get install -y ca-certificates curl openssl cron iptables-persistent
  command -v docker >/dev/null 2>&1 || curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker "$USER" || true
  for R in $1; do
    PORTA=${R%%:*}; ORIGEM=${R#*:}
    if ! sudo iptables -C INPUT -p tcp -s "$ORIGEM" --dport "$PORTA" -m state --state NEW -j ACCEPT 2>/dev/null; then
      POS=$(sudo iptables -L INPUT --line-numbers -n | awk '$2=="REJECT"{print $1; exit}')
      sudo iptables -I INPUT "${POS:-1}" -p tcp -s "$ORIGEM" --dport "$PORTA" -m state --state NEW -j ACCEPT
    fi
  done
  sudo netfilter-persistent save
  sudo mkdir -p "$PASTA"; sudo chown "$USER":"$USER" "$PASTA"
}

DUCK_SUB="${1:?informe o subdomínio do DuckDNS}"
REDE="${2:?informe a faixa da rede interna}"
DOMINIO="${DUCK_SUB}.duckdns.org"
EVOLUTION_VERSAO="v2.3.7"

echo "==> 1/4  Memória extra (3 GB em disco)"
memoria_extra 3G
echo "==> 2/4  Docker e firewall (8080 só para ${REDE})"
docker_e_firewall "8080:${REDE}"

echo "==> 3/4  Senhas e configuração"
if [ ! -f "$PASTA/.env" ]; then
  cat > "$PASTA/.env" <<EOF
DOMINIO=${DOMINIO}
EVOLUTION_API_KEY=$(openssl rand -hex 24)
POSTGRES_SENHA=$(openssl rand -hex 16)
EVOLUTION_VERSAO=${EVOLUTION_VERSAO}
EOF
  chmod 600 "$PASTA/.env"
fi
cat > "$PASTA/docker-compose.yml" <<'EOF'
services:
  evolution-api:
    image: evoapicloud/evolution-api:${EVOLUTION_VERSAO}
    restart: unless-stopped
    ports: ["8080:8080"]
    mem_limit: 600m
    depends_on:
      evolution-postgres:
        condition: service_healthy
      evolution-redis:
        condition: service_healthy
    environment:
      - SERVER_URL=https://evo.${DOMINIO}
      - AUTHENTICATION_TYPE=apikey
      - AUTHENTICATION_API_KEY=${EVOLUTION_API_KEY}
      - AUTHENTICATION_EXPOSE_IN_FETCH_INSTANCES=true
      - LANGUAGE=pt-BR
      - DATABASE_ENABLED=true
      - DATABASE_PROVIDER=postgresql
      - DATABASE_CONNECTION_URI=postgresql://evolution:${POSTGRES_SENHA}@evolution-postgres:5432/evolution?schema=public
      - DATABASE_CONNECTION_CLIENT_NAME=evolution
      - DATABASE_SAVE_DATA_INSTANCE=true
      - DATABASE_SAVE_DATA_NEW_MESSAGE=true
      - CACHE_REDIS_ENABLED=true
      - CACHE_REDIS_URI=redis://evolution-redis:6379/6
      - CACHE_REDIS_PREFIX_KEY=evolution
      - CACHE_LOCAL_ENABLED=false
      - WEBHOOK_GLOBAL_ENABLED=true
      - WEBHOOK_GLOBAL_URL=https://${DOMINIO}/webhook/whatsapp-entrada
      - WEBHOOK_GLOBAL_WEBHOOK_BY_EVENTS=false
      - WEBHOOK_EVENTS_MESSAGES_UPSERT=true
      - TELEMETRY_ENABLED=false
      - DEL_INSTANCE=false
    volumes:
      - evolution_instances:/evolution/instances

  evolution-postgres:
    image: postgres:16-alpine
    restart: unless-stopped
    mem_limit: 300m
    command: ["postgres", "-c", "shared_buffers=32MB", "-c", "max_connections=30"]
    environment:
      - POSTGRES_USER=evolution
      - POSTGRES_PASSWORD=${POSTGRES_SENHA}
      - POSTGRES_DB=evolution
    volumes:
      - postgres_data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U evolution -d evolution"]
      interval: 10s
      timeout: 5s
      retries: 20

  evolution-redis:
    image: redis:7-alpine
    restart: unless-stopped
    mem_limit: 100m
    command: ["redis-server", "--appendonly", "yes", "--maxmemory", "64mb"]
    volumes:
      - redis_data:/data
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 10s
      timeout: 5s
      retries: 20

volumes:
  evolution_instances:
  postgres_data:
  redis_data:
EOF

echo "==> 4/4  Subindo os serviços (a primeira vez demora alguns minutos)"
cd "$PASTA" && sudo docker compose --env-file .env up -d
sleep 20
sudo docker compose ps
echo
echo "PRONTO (micro-whatsapp). A chave da Evolution API ficou em $PASTA/.env (não é mostrada aqui)."
