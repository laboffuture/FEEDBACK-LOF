#!/bin/bash
set -e
cd "$(dirname "$0")"

echo "==> Pulling latest code..."
git stash
git pull
git stash drop 2>/dev/null || true

echo "==> Applying deployment fixes..."

# 1. Backend Dockerfile — use bookworm (stable Debian)
sed -i 's/FROM python:3.10-slim$/FROM python:3.10-slim-bookworm/' backend/Dockerfile

# 2. Pin bcrypt to avoid passlib incompatibility
grep -q "bcrypt==3.2.2" backend/requirements.txt || echo "bcrypt==3.2.2" >> backend/requirements.txt

# 3. Fix Python 3.10 type hint issue in fer_model.py
grep -q "from __future__ import annotations" backend/fer_model.py || \
  sed -i 's/^import os$/from __future__ import annotations\n\nimport os/' backend/fer_model.py

# 4. Fix duplicate className bug in admin/page.tsx
python3 - << 'PYEOF'
import pathlib
f = pathlib.Path("frontend/app/admin/page.tsx")
txt = f.read_text()
bad  = 'className="dot" style={{ width: 10, height: 10, borderRadius: "50%", background: "var(--brand)", boxShadow: "0 0 8px var(--brand)" }} className="animate-pulse-dot"'
good = 'className="animate-pulse-dot" style={{ width: 10, height: 10, borderRadius: "50%", background: "var(--brand)", boxShadow: "0 0 8px var(--brand)" }}'
f.write_text(txt.replace(bad, good))
PYEOF

# 5. Fix frontend Dockerfile — BACKEND_URL at build time + public dir
cat > frontend/Dockerfile << 'EOF'
FROM node:20-alpine AS deps
WORKDIR /app
COPY package.json ./
RUN npm install

FROM node:20-alpine AS builder
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY . .
ARG NEXT_PUBLIC_API_URL=""
ENV NEXT_PUBLIC_API_URL=$NEXT_PUBLIC_API_URL
ENV BACKEND_URL=http://backend:8000
RUN mkdir -p public && npm run build

FROM node:20-alpine AS runner
WORKDIR /app
ENV NODE_ENV=production
COPY --from=builder /app/.next/standalone ./
COPY --from=builder /app/.next/static ./.next/static
COPY --from=builder /app/public ./public
EXPOSE 3000
CMD ["node", "server.js"]
EOF

# 5. docker-compose.yml reads credentials from .env (not committed — see .env.example)
if [ ! -f .env ]; then
  echo "Missing .env — copy .env.example to .env and fill in real values before deploying." >&2
  exit 1
fi

echo "==> Rebuilding containers..."
docker-compose down
docker-compose up -d --build

echo "==> Done! App is live."
docker-compose ps
