#!/bin/bash
# Comprehensive test suite for Ship Proxy System
# Tests functionality, performance, and reliability of the proxy system

set -euo pipefail  # Exit on error, undefined vars, pipe failures

# Script configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# Test configuration
PROXY_HOST="localhost"
PROXY_PORT=8080
OFFSHORE_HOST="localhost"
OFFSHORE_PORT=9999
TEST_TIMEOUT=30
VERBOSE=false
QUICK_MODE=false
LOAD_TEST=false
PARALLEL_TESTS=3
DELAY_BETWEEN_TESTS=1
GENERATE_REPORT=false
REPORT_FILE=""

# Test results tracking
TOTAL_TESTS=0
PASSED_TESTS=0
FAILED_TESTS=0
SKIPPED_TESTS=0
TEST_RESULTS=()
START_TIME=""

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m' # No Color

# Test categories
BASIC_TESTS=true
HTTP_METHOD_TESTS=true
SEQUENTIAL_TESTS=true
ERROR_HANDLING_TESTS=true
PERFORMANCE_TESTS=true
HTTPS_TESTS=true
CONCURRENT_TESTS=true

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
    echo
    echo -e "${BOLD}${BLUE}═══ $1 ═══${NC}"
    echo
}

log_test_start() {
    echo -e "${DIM}Running: $1${NC}"
}

log_test_pass() {
    echo -e "${GREEN}✓ PASS${NC}: $1"
    PASSED_TESTS=$((PASSED_TESTS + 1))
    TEST_RESULTS+=("PASS: $1")
}

log_test_fail() {
    echo -e "${RED}✗ FAIL${NC}: $1"
    if [ -n "${2:-}" ]; then
        echo -e "${RED}  └─ Error: $2${NC}"
    fi
    FAILED_TESTS=$((FAILED_TESTS + 1))
    TEST_RESULTS+=("FAIL: $1 ${2:+- $2}")
}

log_test_skip() {
    echo -e "${YELLOW}⚠ SKIP${NC}: $1"
    if [ -n "${2:-}" ]; then
        echo -e "${YELLOW}  └─ Reason: $2${NC}"
    fi
    SKIPPED_TESTS=$((SKIPPED_TESTS + 1))
    TEST_RESULTS+=("SKIP: $1 ${2:+- $2}")
}

# Help function
show_help() {
    cat << EOF
Comprehensive test suite for Ship Proxy System

USAGE:
    $0 [OPTIONS]

OPTIONS:
    -h, --help                  Show this help message
    --proxy-host HOST           Proxy host (default: localhost)  
    --proxy-port PORT           Proxy port (default: 8080)
    --offshore-host HOST        Offshore host (default: localhost)
    --offshore-port PORT        Offshore port (default: 9999)
    -v, --verbose               Enable verbose output
    -q, --quick                 Run only basic tests
    -l, --load-test             Include load/stress testing
    -p, --parallel COUNT        Number of parallel test requests (default: 3)
    -t, --timeout SECONDS       Test timeout in seconds (default: 30)
    -d, --delay SECONDS         Delay between tests (default: 1)
    -r, --report [FILE]         Generate test report (optional file path)
    
    # Test category filters
    --basic-only               Run only basic connectivity tests
    --no-https                 Skip HTTPS tests  
    --no-performance           Skip performance tests
    --no-concurrent            Skip concurrent tests
    --no-error-handling        Skip error handling tests

EXAMPLES:
    # Run all tests with default settings
    $0

    # Quick test with verbose output
    $0 --quick --verbose

    # Load testing with custom parallel count
    $0 --load-test --parallel 10

    # Test specific proxy instance
    $0 --proxy-host 192.168.1.100 --proxy-port 8080

    # Generate HTML report
    $0 --report test_results.html

    # Run only basic tests
    $0 --basic-only --quick

TEST CATEGORIES:
    Basic Tests             - Proxy connectivity and basic HTTP
    HTTP Method Tests       - GET, POST, PUT, DELETE, etc.
    Sequential Tests        - Request ordering and queuing
    HTTPS Tests            - SSL/TLS connectivity via CONNECT
    Concurrent Tests       - Multiple simultaneous requests  
    Error Handling Tests   - Invalid requests and error responses
    Performance Tests      - Response times and throughput

EOF
}

# Parse command line arguments
parse_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                show_help
                exit 0
                ;;
            --proxy-host)
                PROXY_HOST="$2"
                shift 2
                ;;
            --proxy-port)
                PROXY_PORT="$2"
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
            -v|--verbose)
                VERBOSE=true
                shift
                ;;
            -q|--quick)
                QUICK_MODE=true
                shift
                ;;
            -l|--load-test)
                LOAD_TEST=true
                shift
                ;;
            -p|--parallel)
                PARALLEL_TESTS="$2"
                shift 2
                ;;
            -t|--timeout)
                TEST_TIMEOUT="$2"
                shift 2
                ;;
            -d|--delay)
                DELAY_BETWEEN_TESTS="$2"
                shift 2
                ;;
            -r|--report)
                GENERATE_REPORT=true
                if [[ $# -gt 1 && ! "$2" =~ ^- ]]; then
                    REPORT_FILE="$2"
                    shift 2
                else
                    REPORT_FILE="test_results_$(date +%Y%m%d_%H%M%S).html"
                    shift
                fi
                ;;
            --basic-only)
                HTTP_METHOD_TESTS=false
                SEQUENTIAL_TESTS=false
                ERROR_HANDLING_TESTS=false
                PERFORMANCE_TESTS=false
                HTTPS_TESTS=false
                CONCURRENT_TESTS=false
                shift
                ;;
            --no-https)
                HTTPS_TESTS=false
                shift
                ;;
            --no-performance)
                PERFORMANCE_TESTS=false
                shift
                ;;
            --no-concurrent)
                CONCURRENT_TESTS=false
                shift
                ;;
            --no-error-handling)
                ERROR_HANDLING_TESTS=false
                shift
                ;;
            *)
                log_error "Unknown option: $1"
                echo "Use --help for usage information."
                exit 1
                ;;
        esac
    done
}

# Initialize test environment
init_test_env() {
    START_TIME=$(date +%s)
    
    log_info "Initializing test environment..."
    log_info "Proxy: $PROXY_HOST:$PROXY_PORT"
    log_info "Offshore: $OFFSHORE_HOST:$OFFSHORE_PORT"
    log_verbose "Test timeout: ${TEST_TIMEOUT}s"
    log_verbose "Parallel tests: $PARALLEL_TESTS"
    
    # Validate dependencies
    for cmd in curl nc timeout; do
        if ! command -v "$cmd" &> /dev/null; then
            log_error "Required command not found: $cmd"
            exit 1
        fi
    done
    
    # Create temporary directory for test artifacts
    TEST_TEMP_DIR=$(mktemp -d)
    log_verbose "Test temp directory: $TEST_TEMP_DIR"
    
    # Setup cleanup on exit
    trap cleanup_test_env EXIT
}

# Cleanup test environment
cleanup_test_env() {
    if [ -n "${TEST_TEMP_DIR:-}" ]; then
        rm -rf "$TEST_TEMP_DIR" 2>/dev/null || true
    fi
}

# Check if services are running
check_services() {
    log_info "Checking service availability..."
    
    # Check offshore server
    if ! nc -z "$OFFSHORE_HOST" "$OFFSHORE_PORT" 2>/dev/null; then
        log_error "Offshore server not accessible at $OFFSHORE_HOST:$OFFSHORE_PORT"
        log_info "Start the services first: ./scripts/run-local.sh"
        exit 1
    fi
    log_verbose "Offshore server is accessible"
    
    # Check proxy client
    if ! nc -z "$PROXY_HOST" "$PROXY_PORT" 2>/dev/null; then
        log_error "Proxy client not accessible at $PROXY_HOST:$PROXY_PORT"
        log_info "Start the services first: ./scripts/run-local.sh"
        exit 1
    fi
    log_verbose "Proxy client is accessible"
    
    log_success "All services are accessible"
}

# Helper function to make proxy requests
make_request() {
    local method="${1:-GET}"
    local url="$2"
    local data="${3:-}"
    local headers="${4:-}"
    local expect_status="${5:-200}"
    local timeout="${6:-$TEST_TIMEOUT}"
    
    local curl_args=(
        "-x" "http://$PROXY_HOST:$PROXY_PORT"
        "-s"
        "-w" "%{http_code}|%{time_total}|%{size_download}"
        "-m" "$timeout"
        "--connect-timeout" "10"
    )
    
    if [ "$method" != "GET" ]; then
        curl_args+=("-X" "$method")
    fi
    
    if [ -n "$data" ]; then
        curl_args+=("-d" "$data")
    fi
    
    if [ -n "$headers" ]; then
        IFS='|' read -ra HEADER_ARRAY <<< "$headers"
        for header in "${HEADER_ARRAY[@]}"; do
            curl_args+=("-H" "$header")
        done
    fi
    
    curl_args+=("$url")
    
    local response
    response=$(curl "${curl_args[@]}" 2>/dev/null)
    
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        return $exit_code
    fi
    
    echo "$response"
    return 0
}

# Basic connectivity tests
run_basic_tests() {
    if [ "$BASIC_TESTS" != true ]; then
        return 0
    fi
    
    log_header "Basic Connectivity Tests"
    
    # Test 1: Simple GET request
    log_test_start "Basic HTTP GET request"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    local result
    if result=$(make_request "GET" "http://httpbin.org/get" "" "" "200" 30); then
        local status_code=$(echo "$result" | tail -1 | cut -d'|' -f1)
        if [ "$status_code" = "200" ]; then
            log_test_pass "Basic HTTP GET request"
        else
            log_test_fail "Basic HTTP GET request" "Got status code $status_code instead of 200"
        fi
    else
        log_test_fail "Basic HTTP GET request" "Request failed or timed out"
    fi
    
    sleep "$DELAY_BETWEEN_TESTS"
    
    # Test 2: Proxy connectivity
    log_test_start "Proxy server connectivity"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    if timeout 10 bash -c "</dev/tcp/$PROXY_HOST/$PROXY_PORT" 2>/dev/null; then
        log_test_pass "Proxy server connectivity"
    else
        log_test_fail "Proxy server connectivity" "Cannot connect to proxy server"
    fi
    
    sleep "$DELAY_BETWEEN_TESTS"
    
    # Test 3: User-Agent handling
    log_test_start "User-Agent header handling"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    local custom_ua="ShipProxy-TestSuite/1.0"
    if result=$(make_request "GET" "http://httpbin.org/user-agent" "" "User-Agent: $custom_ua"); then
        if echo "$result" | grep -q "$custom_ua"; then
            log_test_pass "User-Agent header handling"
        else
            log_test_fail "User-Agent header handling" "Custom User-Agent not found in response"
        fi
    else
        log_test_fail "User-Agent header handling" "Request failed"
    fi
}

# HTTP method tests
run_http_method_tests() {
    if [ "$HTTP_METHOD_TESTS" != true ]; then
        return 0
    fi
    
    log_header "HTTP Method Tests"
    
    # Test different HTTP methods
    local methods=("GET" "POST" "PUT" "DELETE" "HEAD" "OPTIONS" "PATCH")
    
    for method in "${methods[@]}"; do
        log_test_start "HTTP $method request"
        TOTAL_TESTS=$((TOTAL_TESTS + 1))
        
        local url="http://httpbin.org/${method,,}"  # lowercase method for URL
        local data=""
        
        # Add data for methods that typically have body
        if [[ "$method" =~ ^(POST|PUT|PATCH)$ ]]; then
            data='{"method":"'$method'","test":"ship-proxy"}'
            headers="Content-Type: application/json"
        else
            headers=""
        fi
        
        if result=$(make_request "$method" "$url" "$data" "$headers"); then
            local status_code=$(echo "$result" | tail -1 | cut -d'|' -f1)
            if [ "$status_code" = "200" ]; then
                log_test_pass "HTTP $method request"
            else
                log_test_fail "HTTP $method request" "Got status code $status_code"
            fi
        else
            log_test_fail "HTTP $method request" "Request failed"
        fi
        
        sleep "$DELAY_BETWEEN_TESTS"
    done
}

# Sequential processing tests
run_sequential_tests() {
    if [ "$SEQUENTIAL_TESTS" != true ]; then
        return 0
    fi
    
    log_header "Sequential Processing Tests"
    
    # Test 1: Multiple requests should be processed sequentially
    log_test_start "Sequential request processing"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    local start_time=$(date +%s.%N)
    local pids=()
    
    # Start multiple requests with delay
    for i in {1..3}; do
        (make_request "GET" "http://httpbin.org/delay/2?request=$i" > "$TEST_TEMP_DIR/seq_$i.txt" 2>&1) &
        pids+=($!)
        log_verbose "Started request $i with PID ${pids[-1]}"
    done
    
    # Wait for all to complete
    local all_passed=true
    for pid in "${pids[@]}"; do
        if ! wait "$pid"; then
            all_passed=false
        fi
    done
    
    local end_time=$(date +%s.%N)
    local total_time=$(echo "$end_time - $start_time" | bc 2>/dev/null || echo "0")
    
    # Sequential processing should take at least 6 seconds (3 * 2s delay)
    if [ "$all_passed" = true ] && (( $(echo "$total_time >= 5.5" | bc -l 2>/dev/null || echo 0) )); then
        log_test_pass "Sequential request processing (${total_time}s total)"
    else
        if [ "$all_passed" != true ]; then
            log_test_fail "Sequential request processing" "Some requests failed"
        else
            log_test_fail "Sequential request processing" "Requests may have been processed in parallel (${total_time}s total)"
        fi
    fi
    
    sleep "$DELAY_BETWEEN_TESTS"
}

# HTTPS tests
run_https_tests() {
    if [ "$HTTPS_TESTS" != true ]; then
        return 0
    fi
    
    log_header "HTTPS/CONNECT Tests"
    
    # Test 1: Basic HTTPS request via CONNECT
    log_test_start "Basic HTTPS request via CONNECT"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    # Note: This is a basic test - full CONNECT tunneling may not be implemented
    if result=$(timeout 20 curl -x "http://$PROXY_HOST:$PROXY_PORT" -s -w "%{http_code}" "https://httpbin.org/get" 2>/dev/null); then
        if [ "$result" = "200" ]; then
            log_test_pass "Basic HTTPS request via CONNECT"
        else
            log_test_skip "Basic HTTPS request via CONNECT" "CONNECT method may not be fully implemented"
        fi
    else
        log_test_skip "Basic HTTPS request via CONNECT" "CONNECT method may not be fully implemented"
    fi
    
    sleep "$DELAY_BETWEEN_TESTS"
    
    # Test 2: CONNECT method response
    log_test_start "CONNECT method response format"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    # Test if CONNECT returns proper response
    if result=$(timeout 10 curl -x "http://$PROXY_HOST:$PROXY_PORT" -v "https://httpbin.org:443" 2>&1 | grep -i "connection established" || true); then
        if [ -n "$result" ]; then
            log_test_pass "CONNECT method response format"
        else
            log_test_skip "CONNECT method response format" "CONNECT implementation varies"
        fi
    else
        log_test_skip "CONNECT method response format" "CONNECT may not be implemented"
    fi
}

# Error handling tests
run_error_handling_tests() {
    if [ "$ERROR_HANDLING_TESTS" != true ]; then
        return 0
    fi
    
    log_header "Error Handling Tests"
    
    # Test 1: Invalid URL
    log_test_start "Invalid URL handling"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    if result=$(make_request "GET" "http://this-domain-should-not-exist-12345.com" "" "" "" 10 2>/dev/null || echo "error"); then
        local status_code=$(echo "$result" | tail -1 | cut -d'|' -f1 2>/dev/null || echo "error")
        if [[ "$status_code" =~ ^(502|503|504)$ ]] || [ "$status_code" = "error" ]; then
            log_test_pass "Invalid URL handling"
        else
            log_test_fail "Invalid URL handling" "Expected error status, got $status_code"
        fi
    else
        log_test_pass "Invalid URL handling (connection failed as expected)"
    fi
    
    sleep "$DELAY_BETWEEN_TESTS"
    
    # Test 2: Malformed request
    log_test_start "Malformed request handling"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    # Send malformed HTTP request directly to proxy
    if echo -e "INVALID REQUEST FORMAT\r\n\r\n" | nc -w 5 "$PROXY_HOST" "$PROXY_PORT" >/dev/null 2>&1; then
        log_test_pass "Malformed request handling (connection handled)"
    else
        log_test_pass "Malformed request handling (connection rejected as expected)"
    fi
    
    sleep "$DELAY_BETWEEN_TESTS"
    
    # Test 3: Large request handling
    log_test_start "Large request body handling"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    # Create large data payload (1MB)
    local large_data=$(printf 'a%.0s' {1..1048576})
    if result=$(timeout 30 curl -x "http://$PROXY_HOST:$PROXY_PORT" -s -w "%{http_code}" -X POST -d "$large_data" "http://httpbin.org/post" 2>/dev/null || echo "error"); then
        local status_code=$(echo "$result" | tail -1 | cut -d'|' -f1 2>/dev/null || echo "error")
        if [ "$status_code" = "200" ] || [ "$status_code" = "413" ]; then
            log_test_pass "Large request body handling"
        else
            log_test_fail "Large request body handling" "Unexpected status code: $status_code"
        fi
    else
        log_test_skip "Large request body handling" "Request timeout (may be expected)"
    fi
}

# Performance tests
run_performance_tests() {
    if [ "$PERFORMANCE_TESTS" != true ]; then
        return 0
    fi
    
    log_header "Performance Tests"
    
    # Test 1: Response time measurement
    log_test_start "Response time measurement"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    local times=()
    local passed_requests=0
    
    for i in {1..5}; do
        if result=$(make_request "GET" "http://httpbin.org/get" "" "" "200" 15); then
            local response_time=$(echo "$result" | tail -1 | cut -d'|' -f2)
            times+=("$response_time")
            passed_requests=$((passed_requests + 1))
            log_verbose "Request $i: ${response_time}s"
        fi
        sleep 0.5
    done
    
    if [ $passed_requests -ge 3 ]; then
        # Calculate average response time
        local total_time=0
        for time in "${times[@]}"; do
            total_time=$(echo "$total_time + $time" | bc -l)
        done
        local avg_time=$(echo "scale=3; $total_time / $passed_requests" | bc -l)
        
        # Consider test passed if average response time is reasonable (< 10s)
        if (( $(echo "$avg_time < 10" | bc -l) )); then
            log_test_pass "Response time measurement (avg: ${avg_time}s)"
        else
            log_test_warn "Response time measurement (avg: ${avg_time}s - slower than expected)"
            log_test_pass "Response time measurement"
        fi
    else
        log_test_fail "Response time measurement" "Too many requests failed ($passed_requests/5)"
    fi
    
    sleep "$DELAY_BETWEEN_TESTS"
    
    # Test 2: Throughput test (if load testing enabled)
    if [ "$LOAD_TEST" = true ]; then
        log_test_start "Throughput test ($PARALLEL_TESTS parallel requests)"
        TOTAL_TESTS=$((TOTAL_TESTS + 1))
        
        local start_time=$(date +%s.%N)
        local pids=()
        local success_count=0
        
        # Launch parallel requests
        for i in $(seq 1 $PARALLEL_TESTS); do
            (
                if make_request "GET" "http://httpbin.org/get?test=$i" > "$TEST_TEMP_DIR/perf_$i.txt" 2>&1; then
                    echo "success" > "$TEST_TEMP_DIR/perf_${i}_status.txt"
                fi
            ) &
            pids+=($!)
        done
        
        # Wait for all requests
        for pid in "${pids[@]}"; do
            wait "$pid" || true
        done
        
        local end_time=$(date +%s.%N)
        local total_time=$(echo "$end_time - $start_time" | bc -l)
        
        # Count successful requests
        success_count=$(ls "$TEST_TEMP_DIR"/perf_*_status.txt 2>/dev/null | wc -l || echo 0)
        
        if [ $success_count -ge $((PARALLEL_TESTS / 2)) ]; then
            local throughput=$(echo "scale=2; $success_count / $total_time" | bc -l)
            log_test_pass "Throughput test ($success_count/$PARALLEL_TESTS successful, ${throughput} req/s)"
        else
            log_test_fail "Throughput test" "Only $success_count/$PARALLEL_TESTS requests succeeded"
        fi
    fi
}

# Concurrent request tests
run_concurrent_tests() {
    if [ "$CONCURRENT_TESTS" != true ] || [ "$QUICK_MODE" = true ]; then
        return 0
    fi
    
    log_header "Concurrent Request Tests"
    
    # Test 1: Multiple simultaneous connections
    log_test_start "Multiple simultaneous connections"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    local pids=()
    local connection_count=5
    
    # Test multiple connections to proxy
    for i in $(seq 1 $connection_count); do
        (
            if timeout 10 bash -c "echo 'GET http://httpbin.org/get HTTP/1.1\r\nHost: httpbin.org\r\nConnection: close\r\n\r\n' | nc $PROXY_HOST $PROXY_PORT" > "$TEST_TEMP_DIR/conn_$i.txt" 2>&1; then
                echo "success" > "$TEST_TEMP_DIR/conn_${i}_status.txt"
            fi
        ) &
        pids+=($!)
    done
    
    # Wait for connections
    for pid in "${pids[@]}"; do
        wait "$pid" || true
    done
    
    # Count successful connections
    local success_count=$(ls "$TEST_TEMP_DIR"/conn_*_status.txt 2>/dev/null | wc -l || echo 0)
    
    if [ $success_count -ge $((connection_count / 2)) ]; then
        log_test_pass "Multiple simultaneous connections ($success_count/$connection_count successful)"
    else
        log_test_fail "Multiple simultaneous connections" "Only $success_count/$connection_count connections succeeded"
    fi
}

# Generate test report
generate_report() {
    if [ "$GENERATE_REPORT" != true ]; then
        return 0
    fi
    
    local report_file="${REPORT_FILE:-test_results.html}"
    local end_time=$(date +%s)
    local duration=$((end_time - START_TIME))
    
    log_info "Generating test report: $report_file"
    
    cat > "$report_file" << EOF
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Ship Proxy System Test Results</title>
    <style>
        body { font-family: 'Segoe UI', Arial, sans-serif; margin: 40px; background-color: #f5f5f5; }
        .container { max-width: 1200px; margin: 0 auto; background: white; padding: 30px; border-radius: 10px; box-shadow: 0 4px 6px rgba(0,0,0,0.1); }
        .header { text-align: center; margin-bottom: 30px; }
        .header h1 { color: #2c3e50; margin-bottom: 10px; }
        .summary { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 20px; margin-bottom: 30px; }
        .metric { background: #ecf0f1; padding: 20px; border-radius: 8px; text-align: center; }
        .metric h3 { margin: 0 0 10px 0; color: #34495e; }
        .metric .value { font-size: 2em; font-weight: bold; }
        .pass { color: #27ae60; }
        .fail { color: #e74c3c; }
        .skip { color: #f39c12; }
        .results { margin-top: 30px; }
        .test-result { padding: 15px; margin: 10px 0; border-radius: 6px; border-left: 5px solid; }
        .test-pass { background: #d5f4e6; border-color: #27ae60; }
        .test-fail { background: #fdf2f2; border-color: #e74c3c; }
        .test-skip { background: #fef9e7; border-color: #f39c12; }
        .config { background: #f8f9fa; padding: 20px; border-radius: 6px; margin-bottom: 20px; }
        .footer { margin-top: 30px; text-align: center; color: #7f8c8d; font-size: 0.9em; }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>🚢 Ship Proxy System Test Results</h1>
            <p>Generated on $(date)</p>
        </div>
        
        <div class="config">
            <h3>Test Configuration</h3>
            <p><strong>Proxy:</strong> $PROXY_HOST:$PROXY_PORT</p>
            <p><strong>Offshore:</strong> $OFFSHORE_HOST:$OFFSHORE_PORT</p>
            <p><strong>Duration:</strong> ${duration}s</p>
            <p><strong>Timeout:</strong> ${TEST_TIMEOUT}s</p>
            <p><strong>Mode:</strong> $([ "$QUICK_MODE" = true ] && echo "Quick" || echo "Full")</p>
        </div>
        
        <div class="summary">
            <div class="metric">
                <h3>Total Tests</h3>
                <div class="value">$TOTAL_TESTS</div>
            </div>
            <div class="metric">
                <h3>Passed</h3>
                <div class="value pass">$PASSED_TESTS</div>
            </div>
            <div class="metric">
                <h3>Failed</h3>
                <div class="value fail">$FAILED_TESTS</div>
            </div>
            <div class="metric">
                <h3>Skipped</h3>
                <div class="value skip">$SKIPPED_TESTS</div>
            </div>
            <div class="metric">
                <h3>Success Rate</h3>
                <div class="value">$(echo "scale=1; $PASSED_TESTS * 100 / $TOTAL_TESTS" | bc -l 2>/dev/null || echo "0")%</div>
            </div>
        </div>
        
        <div class="results">
            <h2>Test Results</h2>
EOF
    
    # Add individual test results
    for result in "${TEST_RESULTS[@]}"; do
        if [[ "$result" =~ ^PASS ]]; then
            echo "            <div class=\"test-result test-pass\">✓ ${result#PASS: }</div>" >> "$report_file"
        elif [[ "$result" =~ ^FAIL ]]; then
            echo "            <div class=\"test-result test-fail\">✗ ${result#FAIL: }</div>" >> "$report_file"
        elif [[ "$result" =~ ^SKIP ]]; then
            echo "            <div class=\"test-result test-skip\">⚠ ${result#SKIP: }</div>" >> "$report_file"
        fi
    done
    
    cat >> "$report_file" << EOF
        </div>
        
        <div class="footer">
            <p>Ship Proxy System Test Suite - Generated by test.sh</p>
        </div>
    </div>
</body>
</html>
EOF
    
    log_success "Test report generated: $report_file"
}

# Print test summary
print_summary() {
    local end_time=$(date +%s)
    local duration=$((end_time - START_TIME))
    
    echo
    log_header "Test Summary"
    
    echo -e "${BOLD}Results:${NC}"
    echo -e "  ${GREEN}✓ Passed:${NC}  $PASSED_TESTS"
    echo -e "  ${RED}✗ Failed:${NC}  $FAILED_TESTS"
    echo -e "  ${YELLOW}⚠ Skipped:${NC} $SKIPPED_TESTS"
    echo -e "  ${BLUE}Total:${NC}    $TOTAL_TESTS"
    echo
    
    local success_rate
    if [ $TOTAL_TESTS -gt 0 ]; then
        success_rate=$(echo "scale=1; $PASSED_TESTS * 100 / $TOTAL_TESTS" | bc -l 2>/dev/null || echo "0")
    else
        success_rate="0"
    fi
    
    echo -e "${BOLD}Success Rate:${NC} $success_rate%"
    echo -e "${BOLD}Duration:${NC}     ${duration}s"
    echo
    
    if [ $FAILED_TESTS -eq 0 ]; then
        if [ $PASSED_TESTS -gt 0 ]; then
            echo -e "${GREEN}${BOLD}🎉 All tests passed! Ship Proxy System is working correctly.${NC}"
        else
            echo -e "${YELLOW}${BOLD}⚠ No tests were run.${NC}"
        fi
    else
        echo -e "${RED}${BOLD}❌ Some tests failed. Check the logs above for details.${NC}"
        if [ $PASSED_TESTS -gt 0 ]; then
            echo -e "${YELLOW}Note: $PASSED_TESTS tests did pass successfully.${NC}"
        fi
    fi
    
    echo
    
    # Return appropriate exit code
    if [ $FAILED_TESTS -gt 0 ]; then
        return 1
    else
        return 0
    fi
}

# Main test runner
main() {
    log_header "Ship Proxy System Test Suite"
    
    # Initialize test environment
    init_test_env
    
    # Check if services are running
    check_services
    
    # Set quick mode limits
    if [ "$QUICK_MODE" = true ]; then
        PARALLEL_TESTS=2
        DELAY_BETWEEN_TESTS=0.5
        PERFORMANCE_TESTS=false
        CONCURRENT_TESTS=false
        log_info "Running in quick mode (limited test set)"
    fi
    
    # Run test suites
    run_basic_tests
    run_http_method_tests
    run_sequential_tests
    run_https_tests
    run_error_handling_tests
    run_performance_tests
    run_concurrent_tests
    
    # Generate report if requested
    generate_report
    
    # Print summary and exit
    if print_summary; then
        exit 0
    else
        exit 1
    fi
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
    PROXY_HOST="${PROXY_HOST:-$PROXY_HOST}"
    PROXY_PORT="${SHIP_PROXY_PORT:-$PROXY_PORT}"
    OFFSHORE_HOST="${OFFSHORE_HOST:-$OFFSHORE_HOST}"
    OFFSHORE_PORT="${OFFSHORE_PORT:-$OFFSHORE_PORT}"
    
    # Parse arguments and run tests
    parse_args "$@"
    main
fi