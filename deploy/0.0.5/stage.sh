#!/bin/bash
set -euo pipefail
k(){ kubectl -n faq-bot "$@"; }
test -x build/bin/migrate
test -f build/frontend/dist/index.html
if [[ -n $(k get pvc faq-005-assets --ignore-not-found -o name) ]]; then
  echo 'Refusing to overwrite an existing asset volume' >&2
  exit 1
fi
k create -f stage.yaml
k wait --for=condition=Ready pod/faq-005-stage --timeout=150s
cd build
tar cf - bin backend/migrations frontend/dist ai/src ai/requirements.lock.txt | k exec -i faq-005-stage -- tar --no-same-owner -xf - -C /assets
k exec faq-005-stage -- sh -ec '
cd /assets/ai
grep -E "^(grpcio|protobuf|typing_extensions)==" requirements.lock.txt > probe.txt
pip install --no-cache-dir --disable-pip-version-check --only-binary=:all: -r probe.txt -t deps
PYTHONPATH=src:deps python -B -m faq_ai.grpc_probe --help
'
