# Установка FAQ Bot в Kubernetes

Для установки без своего реестра с локальным Supabase Auth и Python gRPC используйте [общий чарт 0.0.5](deploy/0.0.5/README.md). Ниже описана установка отдельных чартов с образами из реестра.

## Образы и версия схемы

`releaseVersion` у API и миграций по умолчанию равен `0.0.5`. Используйте один
и тот же образ backend для обоих чартов. Релиз задаёт схему, которую проверяет Job,
и переменные, которые получит API.

| Релиз | Backend-ревизия для сборки | Схема | Настройки |
|---|---|---|---|
| [0.0.1](https://github.com/GlebDesign/faq-bot-backend/blob/dev/docs/upgrade_cluster/release_0.0.1.md) | [`e758d73`](https://github.com/GlebDesign/faq-bot-backend/commit/e758d73ef9a649459cae642f009a94c80b52a779) | 1 | Supabase Auth |
| [0.0.2](https://github.com/GlebDesign/faq-bot-backend/blob/dev/docs/upgrade_cluster/release_0.0.2.md) | [`d1022b4`](https://github.com/GlebDesign/faq-bot-backend/commit/d1022b4ec9a768b3ac35d0e4703ff6ae0ab2515e) | 2 | Транзакционный аудит. Эта ревизия добавляет аудит и содержит миграции 1–2. |
| [0.0.3](https://github.com/GlebDesign/faq-bot-backend/blob/dev/docs/upgrade_cluster/release_0.0.3.md) | [`e3efc83`](https://github.com/GlebDesign/faq-bot-backend/commit/e3efc83a64b643ba8ea388daca0c31b1010f08b6) | 6 | `AGENT_CURSOR_KEY` |
| [0.0.4](https://github.com/GlebDesign/faq-bot-backend/blob/dev/docs/upgrade_cluster/release_0.0.4.md) | [`c52e8d2`](https://github.com/GlebDesign/faq-bot-backend/commit/c52e8d235c02e4d43247486344b90d34ef3e3484) | 10 | Отдельный веб-кабинет, опционально `trial.requests` и `trial.days` |
| [0.0.5](https://github.com/GlebDesign/faq-bot-backend/blob/dev/docs/upgrade_cluster/release_0.0.5.md) | [`1ccc526`](https://github.com/GlebDesign/faq-bot-backend/commit/1ccc526382eae586e2c511b633ef56c427e92d72) | 14 | Кабинетный чат, виджет, поддержка, опциональный AI по mTLS |

Для 0.0.5 используйте указанную ревизию API и [фронтенд e524fe9](https://github.com/GlebDesign/faq-bot-frontend/commit/e524fe942b53cea2371672aeaa486bf215dc8275). Для предыдущих релизов явно укажите соответствующие releaseVersion и теги образов. Для 0.0.4 доступен [фронтенд e651c44](https://github.com/GlebDesign/faq-bot-frontend/commit/e651c4412126e545b3b842903b7995aae5c84d4b).
Dockerfile собирает кабинет с реальными API-режимами и относительным путём `/api`.

```bash
API_REPOSITORY=registry.example.net/faq/backend
FRONTEND_REPOSITORY=registry.example.net/faq/frontend
BACKEND_DIR=/path/to/faq-bot-backend
FRONTEND_DIR=/path/to/faq-bot-frontend

docker build -f "$BACKEND_DIR/backend/Dockerfile" -t "$API_REPOSITORY:0.0.5" "$BACKEND_DIR"
docker build -f faq-bot-frontend/Dockerfile -t "$FRONTEND_REPOSITORY:0.0.5" "$FRONTEND_DIR"
docker push "$API_REPOSITORY:0.0.5"
docker push "$FRONTEND_REPOSITORY:0.0.5"
```

Для установки по digest задайте `image.digest=sha256:…` вместо `image.tag`.
Для приватного реестра укажите в values `imagePullSecrets` с именем секрета в namespace приложения.
Перед запуском проверьте, что в образе backend находится только каталог миграций выбранной
ревизии. `/migrate` применяет весь каталог образа, после чего Job сверяет версию.

## Секреты и подготовка БД

Создайте три секрета из закрытых файлов с переменными в формате `KEY=value`.
Файлы храните вне Git. Секреты подключения используют пароли соответствующих ролей
из CloudNativePG или внешней PostgreSQL.

| Файл и Secret | Ключи |
|---|---|
| `migrations.env` → `faq-bot-migrations-db` | `DATABASE_URL` с ролью `faq_bot_migrator` |
| `api-db.env` → `faq-bot-api-db` | `DATABASE_URL` с ролью `faq_bot_app` |
| `api-auth.env` → `faq-bot-api-auth` | `SUPABASE_KEY` и, начиная с 0.0.3, `AGENT_CURSOR_KEY` (минимум 32 байта, общий для всех реплик) |

Формат DSN для CloudNativePG в этом репозитории выглядит так.

```text
postgresql://ROLE:URL_ENCODED_PASSWORD@faq-bot-pg-rw.faq-bot.svc:5432/faq_bot?sslmode=verify-full&sslrootcert=/etc/pg-ca/ca.crt
```

Оба чарта монтируют `faq-bot-pg-ca` в `/etc/pg-ca`. Для другой БД укажите
`database.caSecretName` и `database.caKey` либо отключите этот mount, если образ
уже доверяет CA сервера. Для внешней БД с другими ролями задайте имя API-роли
в `database.apiRole` чарта миграций.

```bash
SECRET_DIR=/path/to/protected/env
kubectl -n faq-bot create secret generic faq-bot-migrations-db \
  --from-env-file="$SECRET_DIR/migrations.env"
kubectl -n faq-bot create secret generic faq-bot-api-db \
  --from-env-file="$SECRET_DIR/api-db.env"
kubectl -n faq-bot create secret generic faq-bot-api-auth \
  --from-env-file="$SECRET_DIR/api-auth.env"
```

Для новой установки нужна пустая БД. При обновлении запишите текущие версии,
проверьте исходную схему и эффективные права по [инструкции миграций](https://github.com/GlebDesign/faq-bot-backend/blob/1ccc526382eae586e2c511b633ef56c427e92d72/docs/MIGRATIONS.md).
Сделайте резервную копию, проверьте восстановление и остановите старый API.
Для перехода с 0.0.4 на 0.0.5 ожидается схема `10, false`.
При `dirty=true` сначала восстановите согласованное состояние схемы.
Роль мигратора должна владеть таблицами и иметь право создавать их в `public`.
Проверьте, что API не наследует дополнительные права на объекты через членство
в других ролях или `PUBLIC`.

## Накат миграций

```bash
helm upgrade --install faq-backend-bot-migrations ./faq-backend-bot-migrations \
  -n faq-bot --timeout 12m \
  --set-string releaseVersion=0.0.5 --set-string image.repository="$API_REPOSITORY"

kubectl -n faq-bot logs job/faq-backend-bot-migrations-migrate -c migrate
kubectl -n faq-bot logs job/faq-backend-bot-migrations-migrate -c verify-and-grant
```

Helm ждёт завершения Job на каждой установке или обновлении релиза миграций.
Job проверяет исходную схему и отзывает широкие default privileges из старых
настроек CloudNativePG до запуска `/migrate`. Затем Job проверяет итоговую версию
и приводит права API на известных таблицах к требованиям релиза в одной транзакции.
Логи предварительной проверки доступны в контейнере `prepare-database`.
Для 0.0.5 в логах проверочного контейнера ожидается `14 | f`
и `COMMIT`. После успешного прогона повтор с тем же образом безопасен.
Job сохраняется для диагностики и заменяется при следующем запуске. Для
ручной очистки после завершения удалите `job/faq-backend-bot-migrations-migrate`.

Для 0.0.5 заполните согласованный каталог пакетов и отдельно выдайте полномочия
оператора по [инструкции релиза](https://github.com/GlebDesign/faq-bot-backend/blob/dev/docs/upgrade_cluster/release_0.0.5.md).
Для входа и регистрации настройте email/password и правила подтверждения email
в используемом проекте Supabase.

## Запуск API и кабинета

Пример для Ingress с TLS. Создайте TLS-секрет `faq-web-tls` в `faq-bot` и
выберите установленный IngressClass. Оба чарта используют один хост.

```bash
FAQ_HOST=faq.example.net
FAQ_INGRESS_CLASS=nginx

helm upgrade --install faq-backend-bot ./faq-backend-bot -n faq-bot --wait \
  --set-string releaseVersion=0.0.5 --set-string image.repository="$API_REPOSITORY" \
  --set-string auth.supabaseUrl=https://your-project.supabase.co \
  --set-string auth.origin="https://$FAQ_HOST" \
  --set ingress.enabled=true --set-string ingress.className="$FAQ_INGRESS_CLASS" \
  --set-string 'ingress.hosts[0].host'="$FAQ_HOST" \
  --set-string 'ingress.hosts[0].paths[0].path'=/api \
  --set-string 'ingress.hosts[0].paths[0].pathType'=Prefix \
  --set-string 'ingress.tls[0].hosts[0]'="$FAQ_HOST" \
  --set-string 'ingress.tls[0].secretName'=faq-web-tls

helm upgrade --install faq-bot-frontend ./faq-bot-frontend -n faq-bot --wait \
  --set-string image.repository="$FRONTEND_REPOSITORY" \
  --set ingress.enabled=true --set-string ingress.className="$FAQ_INGRESS_CLASS" \
  --set-string ingress.host="$FAQ_HOST" --set-string ingress.tlsSecretName=faq-web-tls

helm test faq-backend-bot -n faq-bot
```

При использовании Gateway API включите `httpRoute` вместо `ingress` и укажите
одинаковые HTTPS listener и hostname для обоих чартов. Если TLS завершается
на внешнем прокси, направьте `/api` в сервис Go и `/` в сервис кабинета.
Сохраняйте URI и заголовки Cookie, Set-Cookie, Origin, X-CSRF-Token,
Idempotency-Key, If-Match, ETag и Cache-Control. `auth.origin` должен совпадать
с внешним HTTPS-origin без завершающего слеша.

Проверьте вход и выход через внешний адрес, а для 0.0.5 — диалоги, повтор отправки
с тем же ключом и заявки на пакеты по сценариям релиза. Readiness проверяет связь
Go API с БД. При откате API и кабинета сначала проверьте совместимость прежних
сборок с текущей схемой на копии данных. Мигратор выполняет только up.

## AI для отдельного чарта API

По умолчанию AI отключён. Для совместимого gRPC-сервиса задайте `ai.enabled=true`, `ai.address` (host:port), `ai.serverName` (DNS SAN сервера) и `ai.tlsSecret` с файлами client.crt, client.key и server-ca.crt. Таймаут `ai.timeout` по умолчанию 5s, максимум 20s. Чарт API не устанавливает сам сервер. Для проверки всех чартов выполните `bash tests/render.sh`.
