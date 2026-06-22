# Instagram Content Pipeline

Оркестрация генерации контента для Instagram: приём темы → генерация текста и промпта изображения через Langflow-агента → сохранение в Google Sheets → превью и одобрение → публикация в контент-план. Оркестратор — [n8n](https://n8n.io), AI-логика — [Langflow](https://www.langflow.org).

## Архитектура

```
Trigger (Telegram /post  ИЛИ  Webhook)
    │
    ▼
Normalize Input            — парсит тему/нишу/аудиторию/тональность/цель, генерирует taskId
    │
    ▼
Call Langflow API          — HTTP POST в Langflow-флоу, получает сгенерированный текст
    │
    ▼
Parse Langflow Response    — эвристически разбивает ответ на текст поста и промпт изображения
    │
    ▼
Save to Google Sheets      — статус draft, лист "Posts"
    │
    ▼
Build Approval URLs        — 4 ссылки-действия на базе resume-webhook паузы
    │
    ▼
Send Preview (Telegram)    — черновик + ссылки
    │
    ▼
Wait for Approval          — выполнение приостановлено до клика по ссылке
    │
    ▼
Route by Action ──┬─ approve     → статус approved → уведомление → лист "ContentPlan"
                   ├─ reject      → статус rejected → уведомление
                   ├─ new_variant → повторный вызов Langflow → новый превью
                   └─ rework      → инструкция по смене тональности
```

Подробное описание шагов и устройства промптов — в коде нод [workflow/instagram_content_pipeline.json](workflow/instagram_content_pipeline.json).

## Стек

- **n8n** — оркестрация, хранение состояния паузы/одобрения, интеграции (Telegram, Google Sheets)
- **Langflow** — AI-агент: генерация текста поста и промпта изображения по структурированному запросу
- **Google Sheets** — журнал черновиков (`Posts`) и контент-план одобренных постов (`ContentPlan`)
- **Docker Compose** — локальный запуск и продакшен-деплой (n8n + Langflow в одной сети)

## Структура репозитория

```
workflow/instagram_content_pipeline.json   — импортируемый n8n-workflow
docker-compose.yml                         — прод-деплой (n8n + Langflow + nginx + SSL)
docker-compose.local.yml                   — локальный запуск для разработки/теста
nginx/default.conf                         — reverse proxy конфиг (прод)
deploy.sh                                  — скрипт первого деплоя на VPS
sheets_schema.json                         — структура листов Google Sheets
.env.example                               — шаблон переменных окружения
```

## Быстрый старт (локально)

1. Скопируй `.env.example` → `.env`, заполни `LANGFLOW_FLOW_URL`, `LANGFLOW_API_KEY`, `GOOGLE_SHEET_ID` (можно временно оставить плейсхолдерами и подставить позже).

2. Запусти сервисы:
   ```bash
   docker compose -f docker-compose.local.yml up -d
   ```
   n8n: http://localhost:5678 · Langflow: http://localhost:7860

3. В **Langflow** (логин `admin` / пароль из `.env`):
   - создай или импортируй флоу с компонентами `ChatInput → ... → ChatOutput`, который принимает текстовый промпт и возвращает текст поста + промпт изображения
   - `Settings → API Keys` → создай ключ → впиши в `.env` как `LANGFLOW_API_KEY`
   - возьми ID флоу из адресной строки → собери `LANGFLOW_FLOW_URL=http://langflow:7860/api/v1/run/<FLOW_ID>`

4. В **Google Sheets**: создай таблицу с двумя листами — `Posts` и `ContentPlan` (заголовки см. [sheets_schema.json](sheets_schema.json)). ID таблицы из URL → в `.env` как `GOOGLE_SHEET_ID`.

5. Перезапусти n8n, чтобы подхватить `.env`:
   ```bash
   docker compose -f docker-compose.local.yml up -d n8n
   ```

6. В **n8n**:
   - создай аккаунт при первом входе
   - `Credentials → Add` → Telegram Bot API (токен от [@BotFather](https://t.me/BotFather)) и Google Sheets OAuth2 API (см. ниже)
   - `Workflows → Import from File` → `workflow/instagram_content_pipeline.json`
   - привяжи credentials к нодам `Telegram Trigger`, `Send Preview to Telegram`, `Notify: *`, `Google Sheets *`
   - активируй workflow

### Настройка Google Sheets OAuth2

1. [Google Cloud Console](https://console.cloud.google.com) → создай проект → включи **Google Sheets API**
2. **OAuth consent screen** → External → добавь свой email в Test users
3. **Credentials → Create OAuth client ID** → Web application → Redirect URI:
   ```
   http://localhost:5678/rest/oauth2-credential/callback
   ```
   (для прод — `https://<твой-домен>/rest/oauth2-credential/callback`)
4. В n8n: `Credentials → Add → Google Sheets OAuth2 API` → вставь Client ID/Secret → Connect

### Тест без Telegram

Workflow содержит альтернативный вход — **Webhook Trigger** (`/webhook/submit-post`), не требующий бота:

```bash
curl -X POST http://localhost:5678/webhook/submit-post \
  -H "Content-Type: application/json" \
  -d '{"text":"/post тема | ниша | аудитория | тональность | цель","chatId":"123","username":"test"}'
```

Telegram-ноды отправки используют `onError: continueRegularOutput` — при отсутствующих credentials выполнение не прерывается, просто запись о посте проходит без уведомления.

## Деплой на VPS (прод)

```bash
cp .env.example .env   # заполни реальными значениями, включая N8N_HOST
./deploy.sh
```

Скрипт получает SSL через certbot, поднимает `docker-compose.yml` (n8n + Langflow + nginx). Дальнейшая настройка (credentials, импорт workflow) — как в локальном гайде выше.

## Важные технические детали

- **n8n Variables (`$vars`) недоступны** в community-редакции (требуют Enterprise-лицензию) — все секреты передаются как переменные окружения контейнера и читаются в workflow через `$env.*`. Для этого в обоих compose-файлах задан `N8N_BLOCK_ENV_ACCESS_IN_NODE=false`.
- **Langflow-контейнер запускается как `root`** — иначе не может писать в смонтированный volume с данными.
- **Healthcheck Langflow** — `/health`, а не `/api/v1/health`.
- Ответ Langflow-агента — свободный текст без строгой схемы; разбор на «текст поста» / «промпт изображения» сделан эвристикой (поиск абзаца с хэштегами как границы), а не парсингом по жёсткому формату.

## Лицензия

MIT — см. [LICENSE](LICENSE).
