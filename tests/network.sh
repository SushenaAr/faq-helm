#!/usr/bin/env bash
# Read-only checks inside the existing containers. No new accounts or DB rows.
set -euo pipefail
k() { kubectl -n faq-bot "$@"; }

k get networkpolicy faq-web faq-api faq-auth faq-ai faq-postgres faq-migrations faq-ai-check
k wait --for=condition=Valid ciliumnetworkpolicy/faq-infrastructure --timeout=30s
k exec deploy/faq-web -- nc -zw3 faq-api 8080
k exec deploy/faq-api -- nc -zw3 faq-auth 8443
k exec deploy/faq-api -- nc -zw3 faq-bot-pg-rw 5432
k exec deploy/faq-auth -c gateway -- nc -zw3 faq-bot-pg-rw 5432
k exec deploy/faq-api -- /app/ai-check -address faq-ai:50051 -server-name faq-ai -tls-dir /tls -expect OK
k exec faq-bot-pg-1 -c postgres -- timeout -k 1 4 bash -c 'exec 3<>/dev/tcp/$KUBERNETES_SERVICE_HOST/443'
# Check direct service IPs so a failed DNS lookup cannot count as a denial.
for peer in faq-auth:8443 faq-ai:50051 faq-bot-pg-rw:5432; do
  ip=$(k get svc "${peer%:*}" -o jsonpath='{.spec.clusterIP}')
  k exec deploy/faq-web -- sh -ec '
    if out=$(nc -zvw2 "$1" "$2" 2>&1); then
      echo "Unexpected access to $1:$2" >&2
      exit 1
    fi
    echo "$out"
    echo "$out" | grep -qi "timed out"
  ' sh "$ip" "${peer#*:}"
done
pg=$(k get svc faq-bot-pg-rw -o jsonpath='{.spec.clusterIP}')
k exec deploy/faq-ai -- python -c '
import socket, sys
try:
    with socket.create_connection((sys.argv[1], 5432), timeout=2):
        sys.exit("Unexpected AI access to PostgreSQL")
except TimeoutError:
    print("AI to PostgreSQL blocked")
' "$pg"
echo 'Network checks passed.'
