#!/usr/bin/env bash
# Run in deploy/0.0.5 on Linux amd64. Only archived release sources are used.
set -euo pipefail
mkdir build
cd build
mkdir bin frontend
backend=1ccc526382eae586e2c511b633ef56c427e92d72
ai=8a270914b5affe407c55ed556e2333bc89f7ab85
web=e524fe942b53cea2371672aeaa486bf215dc8275
git init -q sources
git -C sources fetch --depth 1 https://github.com/GlebDesign/faq-bot-backend.git "$backend" "$ai"
git -C sources fetch --depth 1 https://github.com/GlebDesign/faq-bot-frontend.git "$web"
git -C sources archive "$backend" backend | tar xf -
git -C sources archive "$ai" ai/src/faq ai/src/faq_ai/grpc_probe.py ai/src/faq_ai/__init__.py ai/requirements.lock.txt | tar xf -
git -C sources archive "$web" package.json package-lock.json src public index.html tsconfig.json vite.config.ts | tar xf - -C frontend
(
  cd backend
  export CGO_ENABLED=0 GOOS=linux GOARCH=amd64
  for cmd in api migrate ai-check; do
    go build -trimpath -ldflags="-s -w" -o "../bin/$cmd" "./cmd/$cmd"
  done
)
(
  cd frontend
  npm ci --no-audit --no-fund
  VITE_API_URL=/api VITE_API_MODE=real VITE_AUTH_MODE=real VITE_AGENTS_MODE=real npm run build
)
