# FAQ Bot 0.0.5 в Kubernetes без собственного реестра

Общий чарт `faq-bot` разворачивает четыре сервиса одним релизом `faq-stack`. Понадобятся существующая БД CloudNativePG из [основной инструкции](../../README.md), StorageClass local-path и одна рабочая нода Linux amd64. Приложения читают сборки с одного PVC на этой ноде. Устанавливайте один экземпляр в namespace `faq-bot`. Используйте этот вариант отдельно от установки API и кабинета из собственного реестра.

Для ограничения доступа между сервисами используйте [сетевой профиль Cilium](../../faq-bot/NETWORK.md). Он задаёт доверенные сети для кабинета и сохраняется в параметрах Helm.

## Обновление существующего faq-stack

Из корня репозитория при уже подготовленных Secret и PVC сохраните текущий адрес кабинета и проверьте манифесты. При обновлении этой же версии заново выполнять первичную установку не нужно.

```bash
set -euo pipefail
current=$(mktemp)
trap 'rm -f -- "$current"' EXIT
helm get values faq-stack -n faq-bot --all -o yaml > "$current"
helm template faq-stack ./faq-bot -n faq-bot -f "$current"
helm upgrade faq-stack ./faq-bot -n faq-bot -f "$current" --wait
```

## Первая установка на пустой БД

Выполняйте из корня репозитория на Linux с Helm 3, kubectl, Git, Go 1.24+, Node.js 22 с npm, Python 3 и OpenSSL. Проверьте текущий контекст kubectl. Нужны Pod `faq-bot-pg-1` и секреты `faq-bot-app`, `faq-bot-migrator`, `faq-bot-pg-ca`. Для другой рабочей ноды измените nodeSelector в stage.yaml и имя в команде ниже.

```bash
set -euo pipefail
export FAQ_IP=$(kubectl get node workernode -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')
cd deploy/0.0.5
bash build.sh
bash stage.sh
kubectl -n faq-bot delete pod faq-005-stage
python3 bootstrap.py
bash certs.sh
helm upgrade --install faq-backend-bot-migrations ../../faq-backend-bot-migrations \
  -n faq-bot -f migration-values.yaml --timeout 12m
kubectl -n faq-bot logs job/faq-backend-bot-migrations-migrate -c verify-and-grant
helm upgrade --install faq-stack ../../faq-bot -n faq-bot \
  --set-string origin="https://$FAQ_IP:30443" --wait --timeout 5m
```

Сценарий build.sh фиксирует ревизии Go, фронтенда и Python. Сценарий stage.sh создаёт PVC faq-005-assets и отказывается перезаписывать существующий том. Понадобится доступ к GitHub, Go modules, npm, Docker Hub и PyPI. Мигратор проверяет схему 14 и выдаёт права API. Для базы с данными сначала сделайте резервную копию и проверьте её восстановление.

GoTrue использует отдельную БД faq_auth. Подтверждение почты автоматическое, регистрация открыта. Используйте только в доверенной сети. Обращайтесь по точному адресу `https://<IP рабочей ноды>:30443`. Отпечаток самоподписанного сертификата печатает certs.sh. Храните каталог pki и резервные копии Secret в защищённом месте вне Git. Обновите сертификаты в течение года.

## Проверки

```bash
kubectl -n faq-bot get deploy,pod,svc
kubectl -n faq-bot exec deploy/faq-api -- /app/ai-check -address faq-ai:50051 -server-name faq-ai -tls-dir /tls -expect OK
kubectl -n faq-bot create -f negative.yaml
kubectl -n faq-bot logs -f faq-005-negative --pod-running-timeout=60s
kubectl -n faq-bot delete pod faq-005-negative
```

Для чужого имени в клиентском сертификате ожидается PermissionDenied. В 0.0.5 Python проверяет транспорт mTLS и возвращает no_answer. Модели и индексация документов не включены.

Дополнительная проверка `python3 smoke.py` из deploy/0.0.5 использует FAQ_IP и pki/web.crt. Она создаёт тестовую учётную запись, агента и диалог, проверяет повтор запроса, чтение истории и завершает сеанс. Тестовые данные остаются в БД.
