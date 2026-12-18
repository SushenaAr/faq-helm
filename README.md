# FAQ Bot 0.0.5 в Kubernetes

[Общий чарт с Supabase Auth и AI](deploy/0.0.5/README.md) · [Отдельные чарты с образами из реестра](DEPLOY.md)

## PostgreSQL с CloudNativePG

Инструкция по установке PostgreSQL в Kubernetes. Для готовой БД используйте
[инструкцию по установке приложения](DEPLOY.md).

Схема:

```
StorageClass local-path ──► оператор CloudNativePG ──► Cluster faq-bot-pg (PostgreSQL 17)
   (диски на ноде)            (управляет базами)          база faq_bot, роли migrator / app
```

## Структура репозитория

| Путь | Что это |
|---|---|
| `local-path/local-path-storage-v0.0.37.yaml` | local-path-provisioner (StorageClass `local-path`, `reclaimPolicy: Retain`) |
| `cnpg/values-cnpg-operator.yaml` | values оператора, чарт `cnpg/cloudnative-pg` |
| `cnpg/values-faq-bot-pg.yaml` | values кластера БД, чарт `cnpg/cluster` |
| `faq-backend-bot/` | Helm-чарт Go API |
| `faq-backend-bot-migrations/` | Helm-чарт Job для миграций PostgreSQL и выдачи прав API |
| `faq-bot-frontend/` | Helm-чарт веб-кабинета из релиза 0.0.5 и Dockerfile для его сборки |
| `faq-bot/` | Чарт faq-stack с Go API, кабинетом, Supabase Auth и проверочным Python gRPC-сервисом |
| `deploy/0.0.5/` | Сборка на PVC, подготовка БД и сертификатов, проверки |

## Версии

| Компонент | Версия |
|---|---|
| local-path-provisioner | v0.0.37 |
| Чарт `cnpg/cloudnative-pg` (оператор) | 0.29.1 (CNPG 1.30.1) |
| Чарт `cnpg/cluster` | 0.9.0 |
| Образ PostgreSQL | `ghcr.io/cloudnative-pg/postgresql:17.11-standard-trixie` |

## Требования

- `kubectl` с доступом к кластеру (`kubectl config current-context`)
- `helm` версии 3.8+
- `openssl` для генерации паролей
- Команды ниже написаны для bash (Linux, macOS, Git Bash) и запускаются из корня этого каталога

---

## Шаг 1. StorageClass (local-path)

Нужен, если в кластере нет StorageClass. Проверить: `kubectl get sc`. Без StorageClass PVC базы останется в `Pending`.

```bash
kubectl apply -f local-path/local-path-storage-v0.0.37.yaml

kubectl patch storageclass local-path \
  -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'

kubectl -n local-path-storage rollout status deploy/local-path-provisioner
kubectl get sc        # local-path (default), RECLAIMPOLICY Retain
```

> Данные лежат в `/opt/local-path-provisioner/` на ноде, где запущен под. Это вариант для тестов: если нода упадёт, данные будут недоступны.

## Шаг 2. Оператор CloudNativePG

Устанавливается один раз на весь кластер. Ставит CRD (`Cluster`, `Backup`, `ScheduledBackup`, `Pooler`…) и контроллер, который управляет базами.

```bash
helm repo add cnpg https://cloudnative-pg.github.io/charts
helm repo update

helm upgrade --install cnpg cnpg/cloudnative-pg \
  -n cnpg-system --create-namespace \
  -f cnpg/values-cnpg-operator.yaml \
  --version 0.29.1 --wait --timeout 5m
```

Проверка:

```bash
kubectl -n cnpg-system get pods          # cnpg-cloudnative-pg-... Running
kubectl get crd | grep postgresql.cnpg.io
```

## Шаг 3. Namespace и секреты с паролями

Пароли не хранятся в репозитории. Секреты создаются вручную до установки кластера и должны иметь тип `kubernetes.io/basic-auth`.

| Секрет | Роль | Назначение |
|---|---|---|
| `faq-bot-migrator` | `faq_bot_migrator` | владелец БД, под ним идут миграции (DDL) |
| `faq-bot-app` | `faq_bot_app` | роль API с правами, необходимыми для выбранного релиза |

```bash
kubectl create ns faq-bot

gen(){ openssl rand -base64 32 | tr -d '/+=\n' | cut -c1-28; }

kubectl -n faq-bot create secret generic faq-bot-migrator \
  --type=kubernetes.io/basic-auth \
  --from-literal=username=faq_bot_migrator \
  --from-literal=password="$(gen)"

kubectl -n faq-bot create secret generic faq-bot-app \
  --type=kubernetes.io/basic-auth \
  --from-literal=username=faq_bot_app \
  --from-literal=password="$(gen)"
```

## Шаг 4. Кластер PostgreSQL

Перед установкой можно посмотреть, какой манифест получится:

```bash
helm template faq-bot-pg cnpg/cluster --version 0.9.0 -n faq-bot \
  -f cnpg/values-faq-bot-pg.yaml | less
```

Установка:

```bash
helm upgrade --install faq-bot-pg cnpg/cluster \
  -n faq-bot -f cnpg/values-faq-bot-pg.yaml --version 0.9.0

kubectl -n faq-bot wait cluster/faq-bot-pg --for=condition=Ready --timeout=7m
```

При первом запуске оператор делает следующее:

1. выпускает CA и TLS-сертификаты (CA лежит в секрете `faq-bot-pg-ca`);
2. создаёт PVC и под `faq-bot-pg-1`;
3. выполняет `initdb`: создаёт базу `faq_bot` с владельцем `faq_bot_migrator`;
4. выполняет `postInitApplicationSQL`, чтобы создать роль `faq_bot_app`, отозвать `CREATE` на схему `public` у `PUBLIC` и выдать `USAGE` роли API. Права на таблицы и функции выдаёт Job после миграций;
5. выставляет `faq_bot_app` пароль из секрета `faq-bot-app` (managed roles);
6. создаёт сервисы `faq-bot-pg-rw` (primary), `faq-bot-pg-ro` (только реплики) и `faq-bot-pg-r` (любой инстанс).

## Шаг 5. Проверка

```bash
kubectl -n faq-bot get cluster,pods,pvc,svc
# STATUS: Cluster in healthy state, PVC Bound

# роли и права
kubectl -n faq-bot exec faq-bot-pg-1 -c postgres -- psql -d faq_bot \
  -c '\du' \
  -c '\dn+ public' \
  -c 'select defaclrole::regrole, defaclobjtype, defaclacl from pg_default_acl'

# у faq_bot_app не должно быть CREATE на схему → f
kubectl -n faq-bot exec faq-bot-pg-1 -c postgres -- psql -d faq_bot -tc \
  "select has_schema_privilege('faq_bot_app','public','CREATE')"

# пароль роли применён оператором → faq_bot_app в "reconciled"
kubectl -n faq-bot get cluster faq-bot-pg -o jsonpath='{.status.managedRolesStatus}'
```

Проверка подключения по TLS (`verify-full`) из временного пода:

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: Pod
metadata: { name: pg-e2e, namespace: faq-bot }
spec:
  restartPolicy: Never
  containers:
  - name: psql
    image: postgres:17
    command: ["sleep", "600"]
    env:
    - { name: APP_PW, valueFrom: { secretKeyRef: { name: faq-bot-app, key: password } } }
    volumeMounts: [{ name: ca, mountPath: /etc/pg-ca, readOnly: true }]
  volumes:
  - name: ca
    secret: { secretName: faq-bot-pg-ca, items: [{ key: ca.crt, path: ca.crt }] }
EOF

kubectl -n faq-bot wait pod/pg-e2e --for=condition=Ready --timeout=3m
kubectl -n faq-bot exec pg-e2e -- sh -c 'PGPASSWORD=$APP_PW psql \
  "host=faq-bot-pg-rw.faq-bot.svc dbname=faq_bot user=faq_bot_app sslmode=verify-full sslrootcert=/etc/pg-ca/ca.crt" \
  -c "select current_user, version from pg_stat_ssl where pid = pg_backend_pid()"'
kubectl -n faq-bot delete pod pg-e2e
```

---

## Подключение приложения

| Параметр | Значение |
|---|---|
| Хост (запись) | `faq-bot-pg-rw.faq-bot.svc` |
| Порт | `5432` |
| База | `faq_bot` |
| Мигратор | `faq_bot_migrator`, пароль в секрете `faq-bot-migrator`, ключ `password` |
| API | `faq_bot_app`, пароль в секрете `faq-bot-app`, ключ `password` |
| CA | секрет `faq-bot-pg-ca`, ключ `ca.crt` |

```
# мигратор (Job)
DATABASE_URL=postgres://faq_bot_migrator:<pw>@faq-bot-pg-rw.faq-bot.svc:5432/faq_bot?sslmode=verify-full&sslrootcert=/etc/pg-ca/ca.crt
# API
DATABASE_URL=postgres://faq_bot_app:<pw>@faq-bot-pg-rw.faq-bot.svc:5432/faq_bot?sslmode=verify-full&sslrootcert=/etc/pg-ca/ca.crt
```

- В подах приложения CA (`faq-bot-pg-ca` → `ca.crt`) нужно смонтировать в `/etc/pg-ca`.
- Для `verify-full` хост должен быть `faq-bot-pg-rw.faq-bot.svc`: это имя есть в сертификате.
- Порядок запуска: сначала миграции под `faq_bot_migrator`, потом API.
- Настройка секретов, запуск Job и установка чартов описаны в [DEPLOY.md](DEPLOY.md).
- `max_connections = 50`. Сумма пулов соединений всех реплик API плюс мигратор должна быть меньше этого числа.

Посмотреть пароль:

```bash
kubectl -n faq-bot get secret faq-bot-app -o jsonpath='{.data.password}' | base64 -d; echo
```

---

## Изменения и обновления

Меняются в `cnpg/values-faq-bot-pg.yaml` и применяются через `helm upgrade` (команда из шага 4):

- ресурсы, параметры `postgresql.parameters`;
- число инстансов `cluster.instances`;
- версия образа `cluster.imageName` (оператор сделает rolling update);
- `cluster.roles`.

Смена пароля:

```bash
kubectl -n faq-bot create secret generic faq-bot-app --type=kubernetes.io/basic-auth \
  --from-literal=username=faq_bot_app --from-literal=password='<new>' \
  --dry-run=client -o yaml | kubectl apply -f -
# оператор сам обновит пароль роли в БД
```

> **Важно:** блок `cluster.initdb` (база, владелец, `postInitApplicationSQL`) выполняется только при первом создании кластера. Его изменения не применятся к уже созданной базе: нужно либо выполнить SQL вручную, либо пересоздать кластер с удалением данных.

## Удаление

Порядок обратный установке: сначала база, потом оператор. Если удалить оператор первым, ресурс `Cluster` зависнет на finalizer.

```bash
helm uninstall faq-bot-pg -n faq-bot
helm uninstall cnpg -n cnpg-system        # только если на кластере больше нет баз CNPG
```

Из-за `reclaimPolicy: Retain` данные после удаления PVC остаются на ноде. PV переходит в статус `Released`, а каталог в `/opt/local-path-provisioner/` нужно удалить вручную:

```bash
kubectl get pv
kubectl delete pv <pv-name>
# на ноде: sudo rm -rf /opt/local-path-provisioner/<pv-name>_faq-bot_faq-bot-pg-1
```

## Диагностика

```bash
kubectl -n faq-bot describe cluster faq-bot-pg
kubectl -n faq-bot logs faq-bot-pg-1 -c postgres
kubectl -n cnpg-system logs deploy/cnpg-cloudnative-pg
kubectl -n faq-bot get events --sort-by=.lastTimestamp
```

Подробный статус даёт плагин: `kubectl krew install cnpg`, затем `kubectl cnpg status faq-bot-pg -n faq-bot`.

| Симптом | Причина |
|---|---|
| PVC в `Pending` | нет StorageClass по умолчанию (шаг 1) |
| `Cluster` не создаётся, ошибка webhook | оператор не запущен или ещё стартует (шаг 2) |
| Под в `Pending` (Insufficient memory) | на ноде не хватает памяти, уменьшить `cluster.resources` |
| `password authentication failed` для `faq_bot_app` | проверить `status.managedRolesStatus` и секрет `faq-bot-app` |
| `certificate verify failed` | хост не `faq-bot-pg-rw.faq-bot.svc` или не смонтирован `ca.crt` |

## TODO перед продом

- [ ] Бэкапы: `backups.enabled: true` + S3/MinIO, `ScheduledBackup`
- [ ] Сетевое хранилище (Longhorn, Ceph…) вместо local-path
- [ ] `instances: 3` на разных нодах
- [ ] Мониторинг (Prometheus Operator → `monitoring.enabled: true`)
- [ ] Секреты через External Secrets / Sealed Secrets вместо ручного `kubectl create secret`
