# Ship Proxy Client Dockerfile
# Multi-stage build for optimized production image

# Build stage
FROM python:3.12-slim as builder

# Set environment variables
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

# Install system dependencies needed for building
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc \
    && rm -rf /var/lib/apt/lists/*

# Create working directory
WORKDIR /app

# Copy requirements first (if exists) for better layer caching
COPY requirements.txt* ./

# Install Python dependencies
RUN if [ -f requirements.txt ]; then pip install --no-cache-dir -r requirements.txt; fi

# Production stage
FROM python:3.12-slim

# Set environment variables
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1
ENV PYTHONPATH=/app

# Install runtime dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl \
    netcat-traditional \
    && rm -rf /var/lib/apt/lists/* \
    && apt-get clean

# Create non-root user for security
RUN groupadd -r shipproxy && useradd -r -g shipproxy -u 1001 shipproxy

# Create working directory
WORKDIR /app

# Copy Python packages from builder stage
COPY --from=builder /usr/local/lib/python3.12/site-packages /usr/local/lib/python3.12/site-packages

# Copy the proxy client script
COPY proxy_client.py .

# Create log directory
RUN mkdir -p /tmp && chmod 755 /tmp

# Make the script executable
RUN chmod +x proxy_client.py

# Change ownership to non-root user
RUN chown -R shipproxy:shipproxy /app /tmp

# Switch to non-root user
USER shipproxy

# Expose the proxy port
EXPOSE 8080

# Health check
HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
    CMD curl -f http://localhost:8080 || exit 1

# Set default environment variables
ENV OFFSHORE_HOST=localhost
ENV OFFSHORE_PORT=9999
ENV PROXY_PORT=8080
ENV LOG_LEVEL=INFO

# Create entrypoint script for flexible configuration
RUN echo '#!/bin/bash\n\
set -e\n\
\n\
# Wait for offshore server to be available if specified\n\
if [ "$WAIT_FOR_OFFSHORE" = "true" ] && [ "$OFFSHORE_HOST" != "localhost" ]; then\n\
    echo "Waiting for offshore server at $OFFSHORE_HOST:$OFFSHORE_PORT..."\n\
    timeout=60\n\
    while [ $timeout -gt 0 ]; do\n\
        if nc -z "$OFFSHORE_HOST" "$OFFSHORE_PORT" 2>/dev/null; then\n\
            echo "Offshore server is available!"\n\
            break\n\
        fi\n\
        echo "Waiting for offshore server... ($timeout seconds remaining)"\n\
        sleep 2\n\
        timeout=$((timeout - 2))\n\
    done\n\
    \n\
    if [ $timeout -le 0 ]; then\n\
        echo "ERROR: Offshore server not available after 60 seconds"\n\
        exit 1\n\
    fi\n\
fi\n\
\n\
# Start the ship proxy client\n\
echo "Starting Ship Proxy Client..."\n\
echo "  Listening on port: $PROXY_PORT"\n\
echo "  Offshore server: $OFFSHORE_HOST:$OFFSHORE_PORT"\n\
echo "  Log level: $LOG_LEVEL"\n\
\n\
exec python proxy_client.py \\\n\
    --offshore-host "$OFFSHORE_HOST" \\\n\
    --offshore-port "$OFFSHORE_PORT" \\\n\
    --port "$PROXY_PORT" \\\n\
    --log-level "$LOG_LEVEL"\n\
' > /app/entrypoint.sh && chmod +x /app/entrypoint.sh

# Use the entrypoint script
ENTRYPOINT ["/app/entrypoint.sh"]

# Labels for better container management
LABEL maintainer="Ship Proxy System" \
      version="1.0" \
      description="Ship Proxy Client - Routes HTTP requests through single TCP connection" \
      component="client" \
      service="ship-proxy"