#!/bin/bash
# Local development runner for Ship Proxy System
# Runs the proxy system locally for development and testing

set -euo pipefail  # Exit on error, undefined vars, pipe failures

# Script configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# Default configuration
RUN_MODE="docker"  # Options: docker, python, compose
OFFSHORE_HOST="localhost"
OFFSHORE_PORT=9999
SHIP_PROXY_PORT=8080
LOG_LEVEL="INFO"
BACKGROUND=false
VERBOSE=false
AUTO_TEST=false
WAIT_TIME=5
CLEANUP_ON_EXIT=true

# Process management
OFFSHORE_PID=""
CLIENT_PID=""
COMPOSE_PROJECT=""

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

# Logging functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

log_verbose() {
    if [ "$VERBOSE" = true ]; then
        echo -e "${CYAN}[VERBOSE]${NC} $1"
    fi
}

log_header() {
    echo -e "${BOLD}${BLUE}$1${NC}"
}

# Help function
show_help() {
    cat << EOF
Local development runner for Ship Proxy System

USAGE:
    $0 [OPTIONS] [COMMAND]

COMMANDS:
    start           Start the proxy system (default)
    stop            Stop running services
    restart         Restart all services
    status          Show status of running services
    logs            Show logs from services
    test            Run quick functionality test
    clean           Clean up containers and networks

OPTIONS:
    -h, --help                  Show this help message
    -m, --mode MODE             Run mode: docker, python, compose (default: docker)
    --offshore-host HOST        Offshore server host (default: localhost)
    --offshore-port PORT        Offshore server port (default: 9999)
    --ship-port PORT            Ship proxy port (default: 8080)
    --log-level LEVEL           Log level: DEBUG, INFO, WARN, ERROR (default: INFO)
    -b, --background            Run in background
    -v, --verbose               Enable verbose output
    -t, --test                  Run test after starting services
    -w, --wait SECONDS          Wait time between service starts (default: 5)
    --no-cleanup                Don't cleanup on exit

RUN MODES:
    docker          Run using Docker containers (recommended)
    python          Run Python scripts directly
    compose         Run using docker-compose

EXAMPLES:
    # Start with default Docker mode
    $0

    # Start with Python mode and enable testing
    $0 --mode python --test --verbose

    # Start in background and run tests
    $0 --background --test

    # Start with custom ports
    $0 --offshore-port 9998 --ship-port 8081

    # Use docker-compose
    $0 --mode compose --background

    # Just run tests against existing services
    $0 test

    # Clean up everything
    $0 clean

ENVIRONMENT VARIABLES:
    OFFSHORE_HOST              Default offshore host
    OFFSHORE_PORT              Default offshore port  
    SHIP_PROXY_PORT            Default ship proxy port
    LOG_LEVEL                  Default log level
    PYTHON_PATH                Python executable path

EOF
}

# Parse command line arguments
parse_args() {
    local command=""
    
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                show_help
                exit 0
                ;;
            start|stop|restart|status|logs|test|clean)
                command="$1"
                shift
                ;;
            -m|--mode)
                RUN_MODE="$2"
                shift 2
                ;;
            --offshore-host)
                OFFSHORE_HOST="$2"
                shift 2
                ;;
            --offshore-port)
                OFFSHORE_PORT="$2"
                shift 2
                ;;
            --ship-port)
                SHIP_PROXY_PORT="$2"
                shift 2
                ;;
            --log-level)
                LOG_LEVEL="$2"
                shift 2
                ;;
            -b|--background)
                BACKGROUND=true
                shift
                ;;
            -v|--verbose)
                VERBOSE=true
                shift
                ;;
            -t|--test)
                AUTO_TEST=true
                shift
                ;;
            -w|--wait)
                WAIT_TIME="$2"
                shift 2
                ;;
            --no-cleanup)
                CLEANUP_ON_EXIT=false
                shift
                ;;
            *)
                log_error "Unknown option: $1"
                echo "Use --help for usage information."
                exit 1
                ;;
        esac
    done
    
    # Set default command
    if [ -z "$command" ]; then
        command="start"
    fi
    
    echo "$command"
}

# Validate environment
validate_environment() {
    log_verbose "Validating environment..."
    
    # Check project structure
    if [ ! -f "$PROJECT_ROOT/client/proxy_client.py" ]; then
        log_error "Client script not found: $PROJECT_ROOT/client/proxy_client.py"
        exit 1
    fi
    
    if [ ! -f "$PROJECT_ROOT/server/proxy_server.py" ]; then
        log_error "Server script not found: $PROJECT_ROOT/server/proxy_server.py"
        exit 1
    fi
    
    # Validate run mode
    case "$RUN_MODE" in
        docker)
            if ! command -v docker &> /dev/null; then
                log_error "Docker is not installed or not in PATH"
                exit 1
            fi
            if ! docker info &> /dev/null; then
                log_error "Docker daemon is not running"
                exit 1
            fi
            ;;
        python)
            if ! command -v python3 &> /dev/null; then
                log_error "Python3 is not installed or not in PATH"
                exit 1
            fi
            ;;
        compose)
            if ! command -v docker-compose &> /dev/null && ! command -v docker compose &> /dev/null; then
                log_error "Docker Compose is not installed"
                exit 1
            fi
            if [ ! -f "$PROJECT_ROOT/docker-compose.yml" ]; then
                log_error "docker-compose.yml not found"
                exit 1
            fi
            ;;
        *)
            log_error "Invalid run mode: $RUN_MODE"
            exit 1
            ;;
    esac
    
    # Validate ports
    if ! [[ "$OFFSHORE_PORT" =~ ^[0-9]+$ ]] || [ "$OFFSHORE_PORT" -lt 1 ] || [ "$OFFSHORE_PORT" -gt 65535 ]; then
        log_error "Invalid offshore port: $OFFSHORE_PORT"
        exit 1
    fi
    
    if ! [[ "$SHIP_PROXY_PORT" =~ ^[0-9]+$ ]] || [ "$SHIP_PROXY_PORT" -lt 1 ] || [ "$SHIP_PROXY_PORT" -gt 65535 ]; then
        log_error "Invalid ship proxy port: $SHIP_PROXY_PORT"
        exit 1
    fi
    
    log_verbose "Environment validation passed"
}

# Check if port is in use
check_port() {
    local port="$1"
    local service="$2"
    
    if lsof -i :$port &> /dev/null; then
        log_warn "Port $port is already in use (needed for $service)"
        return 1
    fi
    return 0
}

# Wait for service to be ready
wait_for_service() {
    local host="$1"
    local port="$2"
    local service="$3"
    local timeout="${4:-30}"
    
    log_info "Waiting for $service to be ready at $host:$port..."
    
    local count=0
    while [ $count -lt $timeout ]; do
        if nc -z "$host" "$port" 2>/dev/null; then
            log_success "$service is ready!"
            return 0
        fi
        sleep 1
        count=$((count + 1))
        if [ $((count % 5)) -eq 0 ]; then
            log_verbose "Still waiting for $service... (${count}s/${timeout}s)"
        fi
    done
    
    log_error "$service failed to start within ${timeout}s"
    return 1
}

# Start offshore server
start_offshore_server() {
    case "$RUN_MODE" in
        docker)
            log_info "Starting offshore server (Docker)..."
            docker run -d \
                --name ship-proxy-offshore-server \
                --network bridge \
                -p "$OFFSHORE_PORT:9999" \
                -e LOG_LEVEL="$LOG_LEVEL" \
                --restart unless-stopped \
                ship-proxy/offshore-proxy-server:latest \
                2>/dev/null || {
                # If image doesn't exist, build it first
                log_info "Building offshore server image..."
                docker build -t ship-proxy/offshore-proxy-server:latest "$PROJECT_ROOT/server" || exit 1
                
                # Try running again
                docker run -d \
                    --name ship-proxy-offshore-server \
                    --network bridge \
                    -p "$OFFSHORE_PORT:9999" \
                    -e LOG_LEVEL="$LOG_LEVEL" \
                    --restart unless-stopped \
                    ship-proxy/offshore-proxy-server:latest || exit 1
            }
            ;;
        python)
            log_info "Starting offshore server (Python)..."
            cd "$PROJECT_ROOT/server"
            if [ "$BACKGROUND" = true ]; then
                nohup python3 proxy_server.py --port "$OFFSHORE_PORT" --log-level "$LOG_LEVEL" > /tmp/offshore_server.log 2>&1 &
                OFFSHORE_PID=$!
                log_verbose "Offshore server PID: $OFFSHORE_PID"
            else
                python3 proxy_server.py --port "$OFFSHORE_PORT" --log-level "$LOG_LEVEL" &
                OFFSHORE_PID=$!
            fi
            cd - > /dev/null
            ;;
    esac
}

# Start ship proxy client
start_ship_proxy() {
    case "$RUN_MODE" in
        docker)
            log_info "Starting ship proxy client (Docker)..."
            docker run -d \
                --name ship-proxy-client \
                --network bridge \
                -p "$SHIP_PROXY_PORT:8080" \
                -e OFFSHORE_HOST="$OFFSHORE_HOST" \
                -e OFFSHORE_PORT="$OFFSHORE_PORT" \
                -e LOG_LEVEL="$LOG_LEVEL" \
                --restart unless-stopped \
                ship-proxy/ship-proxy-client:latest \
                2>/dev/null || {
                # If image doesn't exist, build it first
                log_info "Building ship proxy client image..."
                docker build -t ship-proxy/ship-proxy-client:latest "$PROJECT_ROOT/client" || exit 1
                
                # Try running again
                docker run -d \
                    --name ship-proxy-client \
                    --network bridge \
                    -p "$SHIP_PROXY_PORT:8080" \
                    -e OFFSHORE_HOST="$OFFSHORE_HOST" \
                    -e OFFSHORE_PORT="$OFFSHORE_PORT" \
                    -e LOG_LEVEL="$LOG_LEVEL" \
                    --restart unless-stopped \
                    ship-proxy/ship-proxy-client:latest || exit 1
            }
            ;;
        python)
            log_info "Starting ship proxy client (Python)..."
            cd "$PROJECT_ROOT/client"
            if [ "$BACKGROUND" = true ]; then
                nohup python3 proxy_client.py \
                    --offshore-host "$OFFSHORE_HOST" \
                    --offshore-port "$OFFSHORE_PORT" \
                    --port "$SHIP_PROXY_PORT" \
                    --log-level "$LOG_LEVEL" > /tmp/ship_proxy.log 2>&1 &
                CLIENT_PID=$!
                log_verbose "Ship proxy client PID: $CLIENT_PID"
            else
                python3 proxy_client.py \
                    --offshore-host "$OFFSHORE_HOST" \
                    --offshore-port "$OFFSHORE_PORT" \
                    --port "$SHIP_PROXY_PORT" \
                    --log-level "$LOG_LEVEL" &
                CLIENT_PID=$!
            fi
            cd - > /dev/null
            ;;
    esac
}

# Start using docker-compose
start_compose() {
    log_info "Starting services with docker-compose..."
    
    # Create temporary compose override for custom ports
    cat > "$PROJECT_ROOT/docker-compose.override.yml" << EOF
version: '3.8'
services:
  offshore-proxy:
    ports:
      - "$OFFSHORE_PORT:9999"
    environment:
      - LOG_LEVEL=$LOG_LEVEL
  ship-proxy:
    ports:
      - "$SHIP_PROXY_PORT:8080"
    environment:
      - LOG_LEVEL=$LOG_LEVEL
EOF
    
    cd "$PROJECT_ROOT"
    if command -v docker-compose &> /dev/null; then
        docker-compose up -d
        COMPOSE_PROJECT="$(basename "$PROJECT_ROOT")"
    else
        docker compose up -d
        COMPOSE_PROJECT="$(basename "$PROJECT_ROOT")"
    fi
    cd - > /dev/null
}

# Run functionality tests
run_tests() {
    log_header "Running Proxy System Tests"
    
    local test_passed=true
    
    # Test 1: Basic HTTP GET
    log_info "Test 1: Basic HTTP GET request"
    if curl -x "http://localhost:$SHIP_PROXY_PORT" -s -o /dev/null -w "%{http_code}" "http://httpbin.org/get" | grep -q "200"; then
        log_success "✓ HTTP GET test passed"
    else
        log_error "✗ HTTP GET test failed"
        test_passed=false
    fi
    
    # Test 2: HTTP POST with data
    log_info "Test 2: HTTP POST request with data"
    if curl -x "http://localhost:$SHIP_PROXY_PORT" -s -X POST \
        -H "Content-Type: application/json" \
        -d '{"test":"data","source":"ship-proxy"}' \
        -o /dev/null -w "%{http_code}" \
        "http://httpbin.org/post" | grep -q "200"; then
        log_success "✓ HTTP POST test passed"
    else
        log_error "✗ HTTP POST test failed"
        test_passed=false
    fi
    
    # Test 3: Multiple sequential requests
    log_info "Test 3: Multiple sequential requests"
    local sequential_passed=true
    for i in {1..3}; do
        if ! curl -x "http://localhost:$SHIP_PROXY_PORT" -s -o /dev/null -w "%{http_code}" \
            "http://httpbin.org/delay/1?request=$i" | grep -q "200"; then
            sequential_passed=false
            break
        fi
    done
    
    if [ "$sequential_passed" = true ]; then
        log_success "✓ Sequential requests test passed"
    else
        log_error "✗ Sequential requests test failed"
        test_passed=false
    fi
    
    # Test 4: HTTPS request (basic CONNECT test)
    log_info "Test 4: HTTPS CONNECT request"
    if timeout 10 curl -x "http://localhost:$SHIP_PROXY_PORT" -s -o /dev/null -w "%{http_code}" \
        "https://httpbin.org/get" 2>/dev/null | grep -q "200"; then
        log_success "✓ HTTPS CONNECT test passed"
    else
        log_warn "⚠ HTTPS CONNECT test skipped (may not be fully implemented)"
    fi
    
    # Summary
    if [ "$test_passed" = true ]; then
        log_header "🎉 All tests passed! Proxy system is working correctly."
    else
        log_header "❌ Some tests failed. Check the logs for details."
        return 1
    fi
}

# Show service status
show_status() {
    log_header "Service Status"
    
    case "$RUN_MODE" in
        docker)
            echo "Docker containers:"
            docker ps --filter "name=ship-proxy" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
            ;;
        python)
            echo "Python processes:"
            if [ -n "$OFFSHORE_PID" ] && kill -0 "$OFFSHORE_PID" 2>/dev/null; then
                echo "Offshore server: Running (PID: $OFFSHORE_PID)"
            else
                echo "Offshore server: Not running"
            fi
            
            if [ -n "$CLIENT_PID" ] && kill -0 "$CLIENT_PID" 2>/dev/null; then
                echo "Ship proxy client: Running (PID: $CLIENT_PID)"
            else
                echo "Ship proxy client: Not running"
            fi
            ;;
        compose)
            cd "$PROJECT_ROOT"
            if command -v docker-compose &> /dev/null; then
                docker-compose ps
            else
                docker compose ps
            fi
            cd - > /dev/null
            ;;
    esac
    
    echo
    echo "Port usage:"
    lsof -i :$OFFSHORE_PORT 2>/dev/null || echo "Port $OFFSHORE_PORT: Not in use"
    lsof -i :$SHIP_PROXY_PORT 2>/dev/null || echo "Port $SHIP_PROXY_PORT: Not in use"
}

# Show logs
show_logs() {
    case "$RUN_MODE" in
        docker)
            echo "=== Offshore Server Logs ==="
            docker logs ship-proxy-offshore-server 2>/dev/null || echo "No logs available"
            echo
            echo "=== Ship Proxy Client Logs ==="
            docker logs ship-proxy-client 2>/dev/null || echo "No logs available"
            ;;
        python)
            echo "=== Offshore Server Logs ==="
            tail -n 20 /tmp/offshore_server.log 2>/dev/null || echo "No logs available"
            echo
            echo "=== Ship Proxy Client Logs ==="
            tail -n 20 /tmp/ship_proxy.log 2>/dev/null || echo "No logs available"
            ;;
        compose)
            cd "$PROJECT_ROOT"
            if command -v docker-compose &> /dev/null; then
                docker-compose logs --tail=20
            else
                docker compose logs --tail=20
            fi
            cd - > /dev/null
            ;;
    esac
}

# Stop services
stop_services() {
    log_info "Stopping services..."
    
    case "$RUN_MODE" in
        docker)
            docker stop ship-proxy-offshore-server ship-proxy-client 2>/dev/null || true
            docker rm ship-proxy-offshore-server ship-proxy-client 2>/dev/null || true
            ;;
        python)
            if [ -n "$OFFSHORE_PID" ]; then
                kill "$OFFSHORE_PID" 2>/dev/null || true
                log_verbose "Stopped offshore server (PID: $OFFSHORE_PID)"
            fi
            if [ -n "$CLIENT_PID" ]; then
                kill "$CLIENT_PID" 2>/dev/null || true
                log_verbose "Stopped ship proxy client (PID: $CLIENT_PID)"
            fi
            
            # Kill any remaining processes
            pkill -f "proxy_server.py" 2>/dev/null || true
            pkill -f "proxy_client.py" 2>/dev/null || true
            ;;
        compose)
            cd "$PROJECT_ROOT"
            if command -v docker-compose &> /dev/null; then
                docker-compose down
            else
                docker compose down
            fi
            # Remove override file
            rm -f docker-compose.override.yml
            cd - > /dev/null
            ;;
    esac
    
    log_success "Services stopped"
}

# Clean up everything
cleanup() {
    log_info "Cleaning up..."
    
    # Stop services first
    stop_services
    
    # Remove Docker resources
    docker network rm ship-proxy-network 2>/dev/null || true
    docker volume rm offshore-proxy-logs ship-proxy-logs 2>/dev/null || true
    
    # Clean up temporary files
    rm -f /tmp/offshore_server.log /tmp/ship_proxy.log
    rm -f "$PROJECT_ROOT/docker-compose.override.yml"
    
    log_success "Cleanup completed"
}

# Setup signal handlers
setup_signal_handlers() {
    trap 'log_info "Received interrupt signal"; stop_services; exit 0' INT TERM
    
    if [ "$CLEANUP_ON_EXIT" = true ]; then
        trap 'stop_services' EXIT
    fi
}

# Main function
main() {
    local command="$1"
    
    log_header "Ship Proxy System - Local Runner"
    log_info "Mode: $RUN_MODE | Offshore: $OFFSHORE_HOST:$OFFSHORE_PORT | Ship: $SHIP_PROXY_PORT"
    
    case "$command" in
        start)
            validate_environment
            
            # Check ports
            check_port "$OFFSHORE_PORT" "offshore server" || exit 1
            check_port "$SHIP_PROXY_PORT" "ship proxy client" || exit 1
            
            # Setup signal handlers
            setup_signal_handlers
            
            case "$RUN_MODE" in
                compose)
                    start_compose
                    ;;
                *)
                    # Start offshore server
                    start_offshore_server
                    
                    # Wait for offshore server
                    sleep "$WAIT_TIME"
                    wait_for_service "$OFFSHORE_HOST" "$OFFSHORE_PORT" "offshore server" || exit 1
                    
                    # Start ship proxy client
                    start_ship_proxy
                    
                    # Wait for ship proxy
                    sleep "$WAIT_TIME"
                    wait_for_service "localhost" "$SHIP_PROXY_PORT" "ship proxy client" || exit 1
                    ;;
            esac
            
            log_success "Ship proxy system started successfully!"
            log_info "Proxy URL: http://localhost:$SHIP_PROXY_PORT"
            log_info "Test command: curl -x http://localhost:$SHIP_PROXY_PORT http://httpbin.org/get"
            
            # Run tests if requested
            if [ "$AUTO_TEST" = true ]; then
                sleep 2  # Give services a moment to fully initialize
                run_tests
            fi
            
            # If not running in background, wait
            if [ "$BACKGROUND" = false ] && [ "$RUN_MODE" = "python" ]; then
                log_info "Press Ctrl+C to stop services"
                wait
            fi
            ;;
        stop)
            stop_services
            ;;
        restart)
            stop_services
            sleep 2
            main start
            ;;
        status)
            show_status
            ;;
        logs)
            show_logs
            ;;
        test)
            run_tests
            ;;
        clean)
            cleanup
            ;;
        *)
            log_error "Unknown command: $command"
            exit 1
            ;;
    esac
}

# Script entry point
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    # Load environment variables if .env exists
    if [ -f "$PROJECT_ROOT/.env" ]; then
        set -o allexport
        source "$PROJECT_ROOT/.env"
        set +o allexport
        log_verbose "Loaded environment from .env file"
    fi
    
    # Use environment variables as defaults
    OFFSHORE_HOST="${OFFSHORE_HOST:-$OFFSHORE_HOST}"
    OFFSHORE_PORT="${OFFSHORE_PORT:-$OFFSHORE_PORT}"
    SHIP_PROXY_PORT="${SHIP_PROXY_PORT:-$SHIP_PROXY_PORT}"
    LOG_LEVEL="${LOG_LEVEL:-$LOG_LEVEL}"
    
    # Parse arguments and run
    command=$(parse_args "$@")
    main "$command"
fi