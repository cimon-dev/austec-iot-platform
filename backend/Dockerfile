# Multi-stage production Dockerfile for Austec IoT Gateway Backend
# Build from monorepo root: docker build -f backend/Dockerfile .
FROM node:20-alpine AS builder

WORKDIR /workspace

# Copy shared database package first (referenced via file:../database)
COPY database/ ./database/
WORKDIR /workspace/database
RUN npm ci && npm run build

# Copy backend manifests & install dependencies
WORKDIR /workspace/backend
COPY backend/package*.json ./
COPY backend/tsconfig.json ./
RUN npm ci

# Copy backend source & compile TypeScript
COPY backend/src/ ./src/
RUN npm run build

# Production runner stage
FROM node:20-alpine AS runner

WORKDIR /workspace
ENV NODE_ENV=production
ENV PORT=4000

COPY --from=builder /workspace/database /workspace/database
WORKDIR /workspace/backend
COPY backend/package*.json ./
RUN npm ci --omit=dev
COPY --from=builder /workspace/backend/dist ./dist

EXPOSE 4000

CMD ["node", "dist/server.js"]
