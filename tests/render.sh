#!/usr/bin/env bash
# Run at repository root. No Kubernetes connection required.
set -euo pipefail
api=(--set-string image.repository=example/api,auth.origin=https://faq.example.org,auth.supabaseUrl=https://auth.example.org)
migration=(--set-string image.repository=example/api)
web=(--set-string image.repository=example/web)
stack=(--set-string origin=https://faq.example.org:30443)
helm lint faq-backend-bot "${api[@]}" --set ai.enabled=true
helm lint faq-backend-bot-migrations "${migration[@]}"
helm lint faq-bot-frontend "${web[@]}"
helm lint faq-bot "${stack[@]}"
for pair in 0.0.1:1 0.0.2:2 0.0.3:6 0.0.4:10 0.0.5:14; do
  version=${pair%:*}
  schema=${pair#*:}
  manifest=$(helm template api faq-backend-bot "${api[@]}" --set-string releaseVersion="$version")
  grep -Fq "example/api:$version" <<< "$manifest"
  job=$(helm template db faq-backend-bot-migrations "${migration[@]}" --set-string releaseVersion="$version")
  grep -A1 'name: EXPECTED_VERSION' <<< "$job" | grep -F "value: \"$schema\"" >/dev/null
done
manifest=$(helm template api faq-backend-bot "${api[@]}" --set ai.enabled=true,database.caSecretName=)
for item in AGENT_CURSOR_KEY AI_ADDRESS AI_SERVER_NAME AI_TLS_DIR server-ca.crt; do
  grep -Fq "$item" <<< "$manifest"
done
if helm template api faq-backend-bot "${api[@]}" --set ai.enabled=true,releaseVersion=0.0.4 >/dev/null 2>&1; then
  echo 'AI must require 0.0.5' >&2
  exit 1
fi
job=$(helm template db faq-backend-bot-migrations -f deploy/0.0.5/migration-values.yaml)
for item in /app/migrate /pg faq-005-assets faq-005-migrator; do
  grep -Fq "$item" <<< "$job"
done
manifest=$(helm template faq-stack faq-bot "${stack[@]}")
test "$(grep -c '^kind: Deployment' <<< "$manifest")" = 4
grep -Fq 'faq_ai.grpc_probe' <<< "$manifest"
grep -Fq 'supabase/gotrue:' <<< "$manifest"
grep -Fq 'nodePort: 30443' <<< "$manifest"
if grep -q '^kind: .*NetworkPolicy' <<< "$manifest"; then
  echo 'Network policies unexpectedly enabled without the Cilium profile' >&2
  exit 1
fi
if helm template faq-stack faq-bot "${stack[@]}" --set networkPolicy.enabled=true >/dev/null 2>&1; then
  echo 'An empty client CIDR list must fail' >&2
  exit 1
fi
policy=(--set networkPolicy.enabled=true --set-string 'networkPolicy.webClientCIDRs[0]=192.0.2.0/24')
helm lint faq-bot "${stack[@]}" "${policy[@]}"
manifest=$(helm template faq-stack faq-bot "${stack[@]}" "${policy[@]}")
test "$(grep -c '^kind: NetworkPolicy$' <<< "$manifest")" = 7
test "$(grep -c '^kind: CiliumNetworkPolicy$' <<< "$manifest")" = 1
grep -Fq '192.0.2.0/24' <<< "$manifest"
grep -Fq 'toEntities: [kube-apiserver]' <<< "$manifest"
echo 'Release rendering checks passed.'
