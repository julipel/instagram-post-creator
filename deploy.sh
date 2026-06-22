#!/bin/bash
# Деплой на Beget VPS — запускать на сервере
set -e

echo "=== Instagram Content Pipeline Deploy ==="

# 1. Проверка .env
if [ ! -f .env ]; then
  echo "ERROR: .env не найден. Скопируй .env.example → .env и заполни."
  exit 1
fi

# 2. Получение SSL-сертификата (только первый раз)
# Требует: домен привязан к IP сервера, 80 порт свободен
if [ ! -f nginx/ssl/fullchain.pem ]; then
  echo "--- Получаем SSL-сертификат ---"
  DOMAIN=$(grep N8N_HOST .env | cut -d= -f2)

  # Временно останавливаем nginx если запущен
  docker compose stop nginx 2>/dev/null || true

  # Certbot standalone
  docker run --rm \
    -p 80:80 \
    -v "$(pwd)/nginx/ssl:/etc/letsencrypt/live/${DOMAIN}" \
    certbot/certbot certonly \
    --standalone \
    --non-interactive \
    --agree-tos \
    --email admin@${DOMAIN} \
    -d ${DOMAIN}

  echo "SSL получен: nginx/ssl/"
fi

# 3. Замена домена в nginx конфиге
DOMAIN=$(grep N8N_HOST .env | cut -d= -f2)
sed -i "s/YOUR_DOMAIN/${DOMAIN}/g" nginx/default.conf

# 4. Запуск
echo "--- Запускаем сервисы ---"
docker compose pull
docker compose up -d

echo ""
echo "=== Готово ==="
echo "n8n:      https://${DOMAIN}"
echo "Langflow: доступен только внутри Docker-сети"
echo ""
echo "Следующие шаги:"
echo "  1. LANGFLOW_FLOW_URL, LANGFLOW_API_KEY, GOOGLE_SHEET_ID уже передаются n8n из .env"
echo "     (как \$env.* — n8n Variables не используются, т.к. требуют Enterprise-лицензию)"
echo "  2. Открой https://${DOMAIN} → войди в n8n → создай аккаунт"
echo "  3. Создай Telegram Bot credentials (Settings → Credentials) и Google Sheets OAuth2"
echo "  4. Импортируй workflow/instagram_content_pipeline.json"
echo "  5. Привяжи реальные credentials к нодам Telegram/Google Sheets и активируй workflow"
echo "  6. Открой Langflow через: docker exec -it langflow bash"
echo "     или временно expose порт: docker compose exec -p 7860:7860 langflow"
