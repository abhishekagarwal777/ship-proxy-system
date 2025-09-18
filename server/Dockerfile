# Offshore Proxy Server Dockerfile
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
    dnsutils \
    && rm -rf /var/lib/apt/lists/* \
    && apt-get clean

# Create non-root user for security
RUN groupadd -r offshoreproxy && useradd -r -g offshoreproxy -u 1001 offshoreproxy

# Create working directory
WORKDIR /app

# Copy Python packages from builder stage
COPY --from=builder /usr/local/lib/python3.12/site-packages /usr/local/lib/python3.12/site-packages

# Copy the proxy server script
COPY proxy_server.py .

# Create log directory
RUN mkdir -p /tmp && chmod 755 /tmp

# Make the script executable
RUN chmod +x proxy_server.py

# Change ownership to non-root user
RUN chown -R offshoreproxy:offshoreproxy /app /tmp

# Switch to non-root user
USER offshoreproxy

# Expose the server port
EXPOSE 9999

# Health check - verify server is listening
HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
    CMD nc -z localhost ${SERVER_PORT:-9999} || exit 1

# Set default environment variables
ENV SERVER_PORT=9999
ENV BIND_ADDRESS=0.0.0.0
ENV LOG_LEVEL=INFO

# Create entrypoint script for flexible configuration
RUN echo '#!/bin/bash\n\
set -e\n\
\n\
# Validate environment variables\n\
if [ -z "$SERVER_PORT" ]; then\n\
    echo "ERROR: SERVER_PORT environment variable not set"\n\
    exit 1\n\
fi\n\
\n\
if [ "$SERVER_PORT" -lt 1 ] || [ "$SERVER_PORT" -gt 65535 ]; then\n\
    echo "ERROR: SERVER_PORT must be between 1 and 65535"\n\
    exit 1\n\
fi\n\
\n\
# Test DNS resolution (optional check)\n\
if [ "$CHECK_DNS" = "true" ]; then\n\
    echo "Testing DNS resolution..."\n\
    if ! nslookup google.com >/dev/null 2>&1; then\n\
        echo "WARNING: DNS resolution may not be working properly"\n\
    else\n\
        echo "DNS resolution working correctly"\n\
    fi\n\
fi\n\
\n\
# Display startup information\n\
echo "Starting Offshore Proxy Server..."\n\
echo "  Listening on: $BIND_ADDRESS:$SERVER_PORT"\n\
echo "  Log level: $LOG_LEVEL"\n\
echo "  User: $(whoami)"\n\
echo "  Working directory: $(pwd)"\n\
echo "  Python version: $(python --version)"\n\
\n\
# Start the offshore proxy server\n\
exec python proxy_server.py \\\n\
    --port "$SERVER_PORT" \\\n\
    --bind "$BIND_ADDRESS" \\\n\
    --log-level "$LOG_LEVEL"\n\
' > /app/entrypoint.sh && chmod +x /app/entrypoint.sh

# Use the entrypoint script
ENTRYPOINT ["/app/entrypoint.sh"]

# Labels for better container management
LABEL maintainer="Ship Proxy System" \
      version="1.0" \
      description="Offshore Proxy Server - Forwards HTTP requests to the internet" \
      component="server" \
      service="offshore-proxy" \
      ports.9999/tcp="Proxy server port"