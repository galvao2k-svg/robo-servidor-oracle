#!/usr/bin/env bash
# =============================================================================
#  Máquina micro-n8n (Oracle Always Free, 1 GB) - Consultório Dra. Maria Regina
#  Instala: n8n + Caddy (HTTPS automático) + DuckDNS, em Docker.
#  O Caddy também publica o painel da Evolution API (evo.SEU_DOMINIO), que roda na micro-whatsapp.
#  Uso: bash instalar_n8n.sh <subdominio-duckdns> <ip-interno-da-micro-whatsapp>
#  O script pede o token do DuckDNS (não aparece na tela; fica só num arquivo protegido desta máquina).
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
WHATS_IP="${2:?informe o IP interno da micro-whatsapp}"
DOMINIO="${DUCK_SUB}.duckdns.org"
read -rsp "Token do DuckDNS (copie do site duckdns.org; não aparece na tela): " DUCK_TOKEN; echo
# A colagem às vezes traz espaços ou caracteres invisíveis: fica só com letras, números e traços.
DUCK_TOKEN=$(printf "%s" "$DUCK_TOKEN" | tr -cd "A-Za-z0-9-"); echo "Token recebido com ${#DUCK_TOKEN} caracteres (o certo são 36)."; [ ${#DUCK_TOKEN} -eq 36 ] || { echo "Token inválido: rode de novo e cole outra vez."; exit 1; }

echo "==> 1/5  Memória extra (2 GB em disco)"
memoria_extra 2G
echo "==> 2/5  Docker e firewall (80 e 443 abertas)"
docker_e_firewall "80:0.0.0.0/0 443:0.0.0.0/0"

echo "==> 3/5  Apontando ${DOMINIO} para esta máquina (DuckDNS, atualização a cada 5 min)"
cat > "$PASTA/duckdns.sh" <<EOF
#!/usr/bin/env bash
curl -fsS "https://www.duckdns.org/update?domains=${DUCK_SUB}&token=${DUCK_TOKEN}&ip=" -o $PASTA/duckdns.log
EOF
chmod 700 "$PASTA/duckdns.sh"
bash "$PASTA/duckdns.sh"
echo "Resposta do DuckDNS: $(cat $PASTA/duckdns.log) (OK = funcionou)"
( crontab -l 2>/dev/null | grep -v duckdns.sh || true ; echo "*/5 * * * * $PASTA/duckdns.sh >/dev/null 2>&1" ) | crontab -

echo "==> 4/5  Senhas e configuração"
if [ ! -f "$PASTA/.env" ]; then
  cat > "$PASTA/.env" <<EOF
DOMINIO=${DOMINIO}
WHATS_IP=${WHATS_IP}
N8N_ENCRYPTION_KEY=$(openssl rand -hex 24)
EOF
  chmod 600 "$PASTA/.env"
fi
mkdir -p "$PASTA/site"
cat > "$PASTA/site/privacidade.html" <<'EOF'
<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Política de Privacidade | Dra. Maria Regina Binate, Nutricionista</title>
<style>
  body { margin: 0; font-family: Arial, Helvetica, sans-serif; color: #2B303A; background: #EBF4F1; line-height: 1.6; }
  header { background: #2E6F5E; color: #fff; padding: 28px 20px; text-align: center; }
  header h1 { margin: 0 0 6px; font-size: 1.6rem; }
  header p { margin: 0; opacity: .9; }
  main { max-width: 760px; margin: 24px auto; background: #fff; padding: 28px 32px; border-radius: 10px; }
  h2 { color: #2E6F5E; font-size: 1.15rem; margin-top: 28px; border-bottom: 2px solid #EBF4F1; padding-bottom: 4px; }
  a { color: #C67D53; }
  footer { text-align: center; font-size: .85rem; color: #4A8B78; padding: 0 20px 28px; }
</style>
</head>
<body>
<header>
  <h1>Política de Privacidade</h1>
  <p>Dra. Maria Regina Binate · Nutricionista · CRN-3 49536 · Atendimento 100% online</p>
</header>
<main>
  <p>Esta página explica quais dados pessoais o consultório da Dra. Maria Regina Binate coleta, para que eles são usados, onde ficam guardados e como você pode exercer os seus direitos previstos na Lei Geral de Proteção de Dados (Lei nº 13.709/2018, LGPD).</p>

  <h2>1. Quem é a responsável pelos dados</h2>
  <p>Dra. Maria Regina Binate, nutricionista, CRN-3 49536.<br>
  Contato: <a href="mailto:mariareginaanutri@gmail.com">mariareginaanutri@gmail.com</a> · WhatsApp (19) 99314-1418.</p>

  <h2>2. Quais dados coletamos</h2>
  <ul>
    <li><strong>Identificação e contato:</strong> nome, idade, WhatsApp e e-mail.</li>
    <li><strong>Dados de saúde:</strong> respostas dos questionários de triagem e de anamnese, medidas, hábitos alimentares, medicamentos e exames que você enviar.</li>
    <li><strong>Atendimento:</strong> datas de consulta, mensagens trocadas com o consultório pelo WhatsApp e o plano alimentar.</li>
  </ul>

  <h2>3. Para que usamos</h2>
  <ul>
    <li>Realizar a consulta nutricional e elaborar o seu plano alimentar.</li>
    <li>Agendar consultas e retornos e enviar lembretes, confirmações e o plano pelo WhatsApp ou e-mail.</li>
    <li>Acompanhar a sua evolução entre as consultas.</li>
  </ul>
  <p>Os dados de saúde são tratados para a tutela da sua saúde, por profissional de saúde, e com o seu consentimento, conforme os artigos 7º e 11 da LGPD. Não usamos os seus dados para publicidade e não os vendemos.</p>

  <h2>4. Onde os dados ficam</h2>
  <ul>
    <li>Na conta Google do consultório (Formulários, Planilhas, Drive, Agenda e Gmail).</li>
    <li>No servidor próprio da automação do consultório, que organiza as mensagens e os lembretes.</li>
    <li>O assistente automático de mensagens funciona dentro desse servidor: as conversas não são enviadas a serviços de inteligência artificial de terceiros.</li>
    <li>Quando uma ferramenta de inteligência artificial é usada para preparar o rascunho do plano alimentar, você é identificado apenas por um código, sem nome, CPF, endereço ou telefone. Todo plano é revisado e assinado pela nutricionista.</li>
  </ul>

  <h2>5. Uso de dados do Google</h2>
  <p>A automação do consultório acessa apenas as contas Google do próprio consultório, para ler as respostas dos formulários, organizar a planilha de pacientes, ver a agenda e enviar e-mails de atendimento. O uso de informações recebidas das APIs do Google segue a <a href="https://developers.google.com/terms/api-services-user-data-policy" target="_blank" rel="noopener">Política de Dados do Usuário dos Serviços de API do Google</a>, incluindo os requisitos de Uso Limitado.</p>

  <h2>6. Por quanto tempo guardamos</h2>
  <p>O prontuário nutricional é guardado pelo prazo exigido pelas normas do Conselho Federal de Nutricionistas. Mensagens e registros da automação que não fazem parte do prontuário são apagados quando deixam de ser necessários ao atendimento.</p>

  <h2>7. Seus direitos</h2>
  <p>Você pode, a qualquer momento, pedir para confirmar se tratamos os seus dados, acessá-los, corrigi-los, recebê-los em formato de cópia, revogar o consentimento ou pedir a exclusão dos dados que não precisem ser guardados por obrigação legal. Basta escrever para <a href="mailto:mariareginaanutri@gmail.com">mariareginaanutri@gmail.com</a> ou enviar mensagem para o WhatsApp do consultório.</p>

  <h2>8. Segurança</h2>
  <p>O acesso aos dados é restrito à nutricionista e protegido por senha e conexão criptografada (HTTPS). As senhas e chaves do sistema ficam apenas no servidor.</p>

  <h2>9. Atualizações</h2>
  <p>Esta política pode ser atualizada. A data da última versão aparece abaixo.</p>
</main>
<footer>Última atualização: 2 de dezembro de 2026</footer>
</body>
</html>
EOF

cat > "$PASTA/Caddyfile" <<'EOF'
{$DOMINIO} {
	# Página pública de privacidade (exigida pelo app do Google Cloud)
	handle /privacidade {
		root * /srv/site
		rewrite * /privacidade.html
		file_server
	}
	handle {
		reverse_proxy n8n:5678
	}
}

evo.{$DOMINIO} {
	reverse_proxy {$WHATS_IP}:8080
}
EOF

cat > "$PASTA/docker-compose.yml" <<'EOF'
services:
  caddy:
    image: caddy:2
    restart: unless-stopped
    ports: ["80:80", "443:443"]
    mem_limit: 128m
    environment:
      - DOMINIO=${DOMINIO}
      - WHATS_IP=${WHATS_IP}
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - ./site:/srv/site:ro
      - caddy_data:/data
      - caddy_config:/config

  n8n:
    image: docker.n8n.io/n8nio/n8n:latest
    restart: unless-stopped
    mem_limit: 700m
    environment:
      - N8N_HOST=${DOMINIO}
      - N8N_PORT=5678
      - N8N_PROTOCOL=https
      - N8N_WEBHOOK_URL=https://${DOMINIO}/
      - N8N_PROXY_HOPS=1
      - N8N_ENCRYPTION_KEY=${N8N_ENCRYPTION_KEY}
      - GENERIC_TIMEZONE=America/Sao_Paulo
      - TZ=America/Sao_Paulo
      - N8N_DIAGNOSTICS_ENABLED=false
      - N8N_RUNNERS_GRANT_TOKEN_TTL=180
      - EXECUTIONS_DATA_PRUNE=true
      - EXECUTIONS_DATA_MAX_AGE=168
      - NODE_OPTIONS=--max-old-space-size=512
    volumes:
      - n8n_data:/home/node/.n8n

volumes:
  caddy_data:
  caddy_config:
  n8n_data:
EOF

echo "==> 5/5  Subindo os serviços (a primeira vez demora alguns minutos)"
cd "$PASTA" && sudo docker compose --env-file .env up -d
sleep 20
sudo docker compose ps
cat <<EOF

=====================================================================
 PRONTO (micro-n8n)
 Painel do n8n ............ https://${DOMINIO}
 Painel da Evolution API .. https://evo.${DOMINIO}/manager
 Política de privacidade .. https://${DOMINIO}/privacidade
 Se ainda não abrir, aguarde 2 a 5 minutos (o certificado HTTPS é emitido na 1ª visita).
=====================================================================
EOF
