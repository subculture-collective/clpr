# Multi-stage Dockerfile for React frontend

# Build stage
FROM node:24-alpine@sha256:a0b9bf06e4e6193cf7a0f58816cc935ff8c2a908f81e6f1a95432d679c54fbfd AS builder

WORKDIR /app

# Copy package files
COPY frontend/package.json frontend/package-lock.json ./

# Install dependencies
RUN npm ci

# Copy source code and environment file
COPY frontend/ .
# Generated API reference and OpenAPI source, served as text at /openapi/.
# Keep them out of /docs/: that path belongs to the SPA documentation page.
COPY docs/openapi/generated /app/public/openapi
COPY docs/openapi/openapi.yaml /app/public/openapi/openapi.yaml

# Use production environment for build
ARG NODE_ENV=production
ENV NODE_ENV=${NODE_ENV}
ARG VITE_API_BASE_URL=/api/v1
ARG VITE_BASE_URL=/
ARG VITE_PUBLIC_SITE_URL=https://clpr.tv
ENV VITE_API_BASE_URL=${VITE_API_BASE_URL}
ENV VITE_BASE_URL=${VITE_BASE_URL}
ENV VITE_PUBLIC_SITE_URL=${VITE_PUBLIC_SITE_URL}

RUN case "$VITE_PUBLIC_SITE_URL" in \
      http://*|https://*) ;; \
      *) echo "VITE_PUBLIC_SITE_URL must be an absolute HTTP(S) origin" >&2; exit 1 ;; \
    esac

# Remove dev .env file so .env.production is used
RUN rm -f .env .env.local

# Build the application (Vite will use .env.production automatically)
RUN npm run routes:check && npm run routes:nginx && npm run build

# Production stage
FROM nginx:1.31.10-alpine@sha256:7fc0fb4af7bf006aeb31aea88069976060f8f0a0a86b667126742cc17f4e31ae

ARG OCI_REVISION=unknown
ARG OCI_SOURCE=https://git.subcult.tv/subculture-collective/clpr
LABEL org.opencontainers.image.revision="${OCI_REVISION}" \
      org.opencontainers.image.source="${OCI_SOURCE}"

# Copy custom nginx config
COPY --chmod=0444 frontend/nginx.conf /etc/nginx/nginx.conf
COPY --from=builder --chmod=0444 /app/edge-routes.conf /etc/nginx/edge-routes.conf
RUN install -d -m 0755 /etc/nginx/templates
COPY --chmod=0444 frontend/nginx-templates/clpr-backend.conf.template /etc/nginx/templates/clpr-backend.conf.template

# Link previews for /clip/:id are proxied to the backend. BACKEND_URL must be
# reachable from this container (compose: clpr-backend on the shared network).
# The nginx entrypoint renders the template into writable /tmp at start-up and
# takes the resolver from /etc/resolv.conf.
ENV BACKEND_URL=http://clpr-backend:8080 \
    NGINX_ENVSUBST_OUTPUT_DIR=/tmp \
    NGINX_ENTRYPOINT_LOCAL_RESOLVERS=1

# Copy built assets from builder
RUN rm -rf /usr/share/nginx/html/*
COPY --from=builder /app/dist /usr/share/nginx/html
RUN printf '{"source_commit":"%s","repository":"subculture-collective/clpr"}\n' "$OCI_REVISION" \
    > /usr/share/nginx/html/build-info.json \
    && chmod 0444 /usr/share/nginx/html/build-info.json

# Static assets may retain restrictive source modes from the build context.
# nginx runs as an unprivileged user and must be able to traverse and read all
# published files.
RUN chmod -R a+rX /usr/share/nginx/html

# Preserve the favicon asset's canonical source while also serving the
# conventional root URL expected by browsers and crawlers.
RUN cp /usr/share/nginx/html/favicon_io/favicon.ico /usr/share/nginx/html/favicon.ico

# Apply security updates available for the pinned base snapshot.
RUN apk upgrade --no-cache

USER 101:101

# Expose port
EXPOSE 8080

# Health check
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget --no-verbose --tries=1 --spider http://127.0.0.1:8080/health.html || exit 1

# Run nginx
CMD ["nginx", "-g", "daemon off;"]
