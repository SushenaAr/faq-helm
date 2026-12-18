# Сетевой доступ faq-stack

Профиль рассчитан на Cilium с NodeLocal DNSCache на узле, API Kubernetes на TCP 6443 и оператор CloudNativePG в cnpg-system. Включайте его для общего чарта. Перед первой установкой укажите доверенную сеть клиентов, которую видит NodePort с externalTrafficPolicy Local. Сохраните параметры в файле network.local.yaml вне Git. Замените пример своим CIDR.

```yaml
networkPolicy:
  enabled: true
  webClientCIDRs:
    - 192.0.2.0/24
```

При первой установке передайте этот файл через `-f` вместе с origin. Для установленного релиза выполните из корня репозитория следующие команды. Временный файл сохраняет текущие параметры, включая origin для установок со старой версией чарта.

```bash
set -euo pipefail
current=$(mktemp)
trap 'rm -f -- "$current"' EXIT
helm get values faq-stack -n faq-bot --all -o yaml > "$current"
helm upgrade faq-stack ./faq-bot -n faq-bot -f "$current" -f network.local.yaml --atomic --timeout 90s
bash tests/network.sh
```

При дальнейших обновлениях сохраняйте настройки сети. В общих значениях чарта профиль выключен для совместимости с другими сетевыми плагинами. При включённом профиле пустой список webClientCIDRs блокирует рендеринг.

| Инициатор | Назначение | Порт TCP |
| --- | --- | --- |
| Доверенная сеть клиентов и другие ноды кластера (remote-node) | faq-web | NodePort 30443 → 8443 |
| faq-web | faq-api | 8080 |
| faq-api | faq-auth | 8443 |
| faq-api, проверка сертификата | faq-ai | 50051 |
| faq-api, faq-auth, мигратор, реплики БД | PostgreSQL | 5432 |
| Оператор CloudNativePG | Менеджер экземпляра БД | 8000 |
| Менеджер экземпляра БД | kube-apiserver | 6443 |

Политика Cilium также разрешает TCP и UDP 53 к локальному узлу для DNS всем указанным клиентам внутри релиза, кроме AI. У AI нет разрешённых исходящих подключений. При смене NodeLocal DNSCache на CoreDNS или подключении Ollama, SMTP, мониторинга либо внешнего хранилища обновите правила до запуска новых зависимостей.

Семь NetworkPolicy выбирают конкретные поды. Прочие поды не получают доступ к внутренним сервисам по умолчанию. Создание подов с доверенными метками должно контролироваться RBAC. Правила разрешений суммируются с другими политиками. Доступ с самого узла, включая проверки kubelet, регулируется отдельно.

Для миграций учитывается метка batch.kubernetes.io/job-name. При другом имени Helm-релиза укажите реальные имена Job в networkPolicy.migrationJobs. Для отрицательного теста mTLS нужна метка faq-bot.io/task=ai-check из deploy/0.0.5/negative.yaml.

Проверки tests/network.sh используют уже работающие контейнеры. Ожидаемые таймауты подтверждают запрет прямых соединений. Состояние контроллера и БД проверяйте через `kubectl -n faq-bot get networkpolicy,cnp,cluster.postgresql.cnpg.io`.

[Семантика NetworkPolicy в Kubernetes](https://kubernetes.io/docs/concepts/services-networking/network-policies/) и [выбор host и kube-apiserver в Cilium](https://docs.cilium.io/en/stable/security/policy/layer3/).
