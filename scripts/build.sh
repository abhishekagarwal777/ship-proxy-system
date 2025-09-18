#!/bin/bash
# Build script for Ship Proxy System
# Builds Docker images for both client and server components

set -euo pipefail  # Exit on error, undefined vars, pipe failures

# Script configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
BUILD_DATE=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
GIT_COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo "unknown")
GIT_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")

# Default configuration
REGISTRY=""
TAG="latest"
PUSH_IMAGES=false
BUILD_CLIENT=true
BUILD_SERVER=true
VERBOSE=false
NO_CACHE=false
PARALLEL=true

# Image names
CLIENT_IMAGE="ship-proxy/ship-proxy-client"
SERVER_IMAGE="ship-proxy/offshore-proxy-server"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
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
        echo -e "${BLUE}[VERBOSE]${NC} $1"
    fi
}

# Help function
show_help() {
    cat << EOF
Build script for Ship Proxy System

USAGE:
    $0 [OPTIONS]

OPTIONS:
    -h, --help              Show this help message
    -t, --tag TAG           Docker tag to use (default: latest)
    -r, --registry REGISTRY Docker registry prefix (e.g., docker.io/username)
    -p, --push              Push images to registry after building
    -c, --client-only       Build only the client image
    -s, --server-only       Build only the server image
    -v, --verbose           Enable verbose output
    --no-cache              Build without using Docker cache
    --no-parallel           Build images sequentially instead of in parallel
    --platform PLATFORM     Target platform (e.g., linux/amd64,linux/arm64)

EXAMPLES:
    # Build both images with default settings
    $0

    # Build and push with custom tag
    $0 --tag v1.0.0 --push

    # Build only client for specific registry
    $0 --client-only --registry myregistry.com/myuser --tag latest

    # Build for multiple platforms
    $0 --platform linux/amd64,linux/arm64 --push

    # Build with no cache and verbose output
    $0 --no-cache --verbose

ENVIRONMENT VARIABLES:
    DOCKER_REGISTRY         Default registry prefix
    DOCKER_TAG              Default tag
    DOCKER_BUILDKIT         Enable BuildKit (recommended: 1)
    DOCKER_CLI_EXPERIMENTAL Enable experimental features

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
            -t|--tag)
                TAG="$2"
                shift 2
                ;;
            -r|--registry)
                REGISTRY="$2"
                shift 2
                ;;
            -p|--push)
                PUSH_IMAGES=true
                shift
                ;;
            -c|--client-only)
                BUILD_CLIENT=true
                BUILD_SERVER=false
                shift
                ;;
            -s|--server-only)
                BUILD_CLIENT=false
                BUILD_SERVER=true
                shift
                ;;
            -v|--verbose)
                VERBOSE=true
                shift
                ;;
            --no-cache)
                NO_CACHE=true
                shift
                ;;
            --no-parallel)
                PARALLEL=false
                shift
                ;;
            --platform)
                PLATFORM="$2"
                shift 2
                ;;
            *)
                log_error "Unknown option: $1"
                echo "Use --help for usage information."
                exit 1
                ;;
        esac
    done
}

# Validate environment
validate_environment() {
    log_info "Validating build environment..."
    
    # Check if Docker is installed and running
    if ! command -v docker &> /dev/null; then
        log_error "Docker is not installed or not in PATH"
        exit 1
    fi
    
    if ! docker info &> /dev/null; then
        log_error "Docker daemon is not running"
        exit 1
    fi
    
    # Check Docker version
    DOCKER_VERSION=$(docker version --format '{{.Server.Version}}' 2>/dev/null || echo "unknown")
    log_verbose "Docker version: $DOCKER_VERSION"
    
    # Enable BuildKit if available
    if [ "${DOCKER_BUILDKIT:-}" != "1" ]; then
        export DOCKER_BUILDKIT=1
        log_verbose "Enabled Docker BuildKit"
    fi
    
    # Check if we're in the correct directory
    if [ ! -f "$PROJECT_ROOT/docker-compose.yml" ]; then
        log_error "Not in ship-proxy-system project root directory"
        exit 1
    fi
    
    # Check if Dockerfiles exist
    if [ "$BUILD_CLIENT" = true ] && [ ! -f "$PROJECT_ROOT/client/Dockerfile" ]; then
        log_error "Client Dockerfile not found at $PROJECT_ROOT/client/Dockerfile"
        exit 1
    fi
    
    if [ "$BUILD_SERVER" = true ] && [ ! -f "$PROJECT_ROOT/server/Dockerfile" ]; then
        log_error "Server Dockerfile not found at $PROJECT_ROOT/server/Dockerfile"
        exit 1
    fi
    
    log_success "Environment validation passed"
}

# Prepare image names with registry and tag
prepare_image_names() {
    if [ -n "$REGISTRY" ]; then
        CLIENT_IMAGE="${REGISTRY}/${CLIENT_IMAGE}"
        SERVER_IMAGE="${REGISTRY}/${SERVER_IMAGE}"
    fi
    
    CLIENT_IMAGE="${CLIENT_IMAGE}:${TAG}"
    SERVER_IMAGE="${SERVER_IMAGE}:${TAG}"
    
    log_verbose "Client image: $CLIENT_IMAGE"
    log_verbose "Server image: $SERVER_IMAGE"
}

# Build Docker image
build_image() {
    local component="$1"
    local dockerfile_path="$2"
    local image_name="$3"
    local context_path="$4"
    
    log_info "Building $component image: $image_name"
    
    # Prepare build arguments
    local build_args=(
        "--file" "$dockerfile_path"
        "--tag" "$image_name"
        "--label" "org.opencontainers.image.created=$BUILD_DATE"
        "--label" "org.opencontainers.image.revision=$GIT_COMMIT"
        "--label" "org.opencontainers.image.source=https://github.com/yourusername/ship-proxy-system"
        "--label" "com.shipproxy.component=$component"
        "--label" "com.shipproxy.version=$TAG"
        "--label" "com.shipproxy.git.branch=$GIT_BRANCH"
        "--label" "com.shipproxy.git.commit=$GIT_COMMIT"
    )
    
    # Add platform if specified
    if [ -n "${PLATFORM:-}" ]; then
        build_args+=("--platform" "$PLATFORM")
    fi
    
    # Add no-cache if specified
    if [ "$NO_CACHE" = true ]; then
        build_args+=("--no-cache")
    fi
    
    # Add verbose output if needed
    if [ "$VERBOSE" = true ]; then
        build_args+=("--progress" "plain")
    fi
    
    # Add context path
    build_args+=("$context_path")
    
    # Execute build
    local start_time=$(date +%s)
    
    if docker build "${build_args[@]}"; then
        local end_time=$(date +%s)
        local duration=$((end_time - start_time))
        log_success "$component image built successfully in ${duration}s"
        
        # Show image size
        local image_size=$(docker images --format "table {{.Size}}" "$image_name" | tail -n 1)
        log_verbose "$component image size: $image_size"
        
        return 0
    else
        log_error "Failed to build $component image"
        return 1
    fi
}

# Build client image
build_client() {
    build_image "client" "$PROJECT_ROOT/client/Dockerfile" "$CLIENT_IMAGE" "$PROJECT_ROOT/client"
}

# Build server image
build_server() {
    build_image "server" "$PROJECT_ROOT/server/Dockerfile" "$SERVER_IMAGE" "$PROJECT_ROOT/server"
}

# Push image to registry
push_image() {
    local image_name="$1"
    local component="$2"
    
    log_info "Pushing $component image: $image_name"
    
    if docker push "$image_name"; then
        log_success "$component image pushed successfully"
    else
        log_error "Failed to push $component image"
        return 1
    fi
}

# Clean up old images
cleanup_images() {
    log_info "Cleaning up old images..."
    
    # Remove dangling images
    if docker image prune -f &> /dev/null; then
        log_verbose "Removed dangling images"
    fi
    
    # Remove old versions of our images (keep last 3)
    for image_base in "ship-proxy/ship-proxy-client" "ship-proxy/offshore-proxy-server"; do
        if [ -n "$REGISTRY" ]; then
            image_base="${REGISTRY}/${image_base}"
        fi
        
        # Get image IDs sorted by creation date (oldest first)
        local old_images=$(docker images --format "{{.ID}}" --filter "reference=${image_base}" | tail -n +4)
        
        if [ -n "$old_images" ]; then
            echo "$old_images" | xargs docker rmi -f &> /dev/null || true
            log_verbose "Cleaned up old versions of $image_base"
        fi
    done
}

# Main build function
main() {
    log_info "Starting Ship Proxy System build"
    log_info "Build configuration:"
    log_info "  Tag: $TAG"
    log_info "  Registry: ${REGISTRY:-"(none)"}"
    log_info "  Build Client: $BUILD_CLIENT"
    log_info "  Build Server: $BUILD_SERVER"
    log_info "  Push Images: $PUSH_IMAGES"
    log_info "  No Cache: $NO_CACHE"
    log_info "  Platform: ${PLATFORM:-"(default)"}"
    log_info "  Git Commit: $GIT_COMMIT"
    log_info "  Git Branch: $GIT_BRANCH"
    
    # Start timing
    local total_start_time=$(date +%s)
    
    # Build images
    local build_pids=()
    
    if [ "$BUILD_CLIENT" = true ] && [ "$BUILD_SERVER" = true ] && [ "$PARALLEL" = true ]; then
        # Build in parallel
        log_info "Building images in parallel..."
        build_client &
        build_pids+=($!)
        build_server &
        build_pids+=($!)
        
        # Wait for both builds to complete
        local failed=false
        for pid in "${build_pids[@]}"; do
            if ! wait "$pid"; then
                failed=true
            fi
        done
        
        if [ "$failed" = true ]; then
            log_error "One or more builds failed"
            exit 1
        fi
    else
        # Build sequentially
        if [ "$BUILD_CLIENT" = true ]; then
            build_client || exit 1
        fi
        
        if [ "$BUILD_SERVER" = true ]; then
            build_server || exit 1
        fi
    fi
    
    # Push images if requested
    if [ "$PUSH_IMAGES" = true ]; then
        if [ "$BUILD_CLIENT" = true ]; then
            push_image "$CLIENT_IMAGE" "client" || exit 1
        fi
        
        if [ "$BUILD_SERVER" = true ]; then
            push_image "$SERVER_IMAGE" "server" || exit 1
        fi
    fi
    
    # Cleanup old images
    cleanup_images
    
    # Calculate total time
    local total_end_time=$(date +%s)
    local total_duration=$((total_end_time - total_start_time))
    
    log_success "Build completed successfully in ${total_duration}s"
    
    # Show final image information
    log_info "Built images:"
    if [ "$BUILD_CLIENT" = true ]; then
        docker images --format "table {{.Repository}}:{{.Tag}}\t{{.Size}}\t{{.CreatedSince}}" --filter "reference=$CLIENT_IMAGE"
    fi
    if [ "$BUILD_SERVER" = true ]; then
        docker images --format "table {{.Repository}}:{{.Tag}}\t{{.Size}}\t{{.CreatedSince}}" --filter "reference=$SERVER_IMAGE"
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
    REGISTRY="${DOCKER_REGISTRY:-$REGISTRY}"
    TAG="${DOCKER_TAG:-$TAG}"
    
    # Parse arguments
    parse_args "$@"
    
    # Validate and build
    validate_environment
    prepare_image_names
    main
fi