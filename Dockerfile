# ── Build stage ──────────────────────────────────────────────────────────────
FROM node:20-alpine AS builder

WORKDIR /app

COPY package*.json ./
RUN npm ci --only=production && npm cache clean --force

# ── Runtime stage ─────────────────────────────────────────────────────────────
FROM node:20-alpine AS runtime

# Security: non-root user
RUN addgroup -S appgroup && adduser -S appuser -G appgroup

WORKDIR /app

# Copy only production deps from builder
COPY --from=builder /app/node_modules ./node_modules
COPY src/ ./src/

# Metadata labels
LABEL org.opencontainers.image.title="devops-for-node" \
      org.opencontainers.image.description="Simple Node.js status API" \
      org.opencontainers.image.source="https://github.com/YOUR_ORG/devops-for-node"

ENV NODE_ENV=production \
    PORT=3000 \
    HOST=0.0.0.0

# Health check — ECS uses this for task health
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD wget -qO- http://localhost:3000/health || exit 1

USER appuser

EXPOSE 3000

CMD ["node", "src/server.js"]
