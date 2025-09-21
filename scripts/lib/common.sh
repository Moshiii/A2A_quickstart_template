#!/bin/bash

# A2A Agents Common Library
# Shared functions and configurations for deployment scripts

# Exit on error
set -e
set -o pipefail

# Global configuration
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../" && pwd)"
readonly PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Environment variables with defaults
export ENVIRONMENT="${ENVIRONMENT:-prod}"
export AWS_REGION="${AWS_REGION:-us-east-1}"
export AWS_ACCOUNT_ID="${AWS_ACCOUNT_ID:-$(aws sts get-caller-identity --query Account --output text 2>/dev/null || echo "")}"

# Service configuration
SERVICE_NAMES=("client" "trending-agent" "analyzer-agent" "host-agent")
SERVICE_CONFIGS=("8080:VPC_AND_INTERNET:0.5 vCPU:1 GB" "10020:VPC_ONLY:0.5 vCPU:1 GB" "10021:VPC_ONLY:0.5 vCPU:1 GB" "10022:VPC_ONLY:0.5 vCPU:1 GB")

# Function to get service configuration
get_service_config() {
    local service_name=$1
    for i in "${!SERVICE_NAMES[@]}"; do
        if [ "${SERVICE_NAMES[$i]}" = "$service_name" ]; then
            echo "${SERVICE_CONFIGS[$i]}"
            return
        fi
    done
    echo ""
}

# Colors for output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m' # No Color

# Logging functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1" >&2
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1" >&2
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1" >&2
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

# Cleanup function
cleanup_temp_files() {
    local temp_pattern="/tmp/*-service.json /tmp/*-update.json /tmp/*-rollback.json /tmp/*-apprunner.yaml"
    for pattern in $temp_pattern; do
        rm -f $pattern 2>/dev/null || true
    done
}

# Set trap for cleanup on exit
trap cleanup_temp_files EXIT

# Input validation functions
validate_environment() {
    local env=$1
    case "$env" in
        dev|staging|prod)
            return 0
            ;;
        *)
            log_error "Invalid environment: $env. Must be dev, staging, or prod"
            return 1
            ;;
    esac
}

validate_service_name() {
    local service=$1
    case "$service" in
        client|trending-agent|analyzer-agent|host-agent|all)
            return 0
            ;;
        *)
            log_error "Invalid service: $service. Must be client, trending-agent, analyzer-agent, host-agent, or all"
            return 1
            ;;
    esac
}

validate_aws_region() {
    local region=$1
    if [[ ! "$region" =~ ^[a-z]{2}-[a-z]+-[0-9]$ ]]; then
        log_error "Invalid AWS region format: $region"
        return 1
    fi
    return 0
}

validate_image_tag() {
    local tag=$1
    # Allow alphanumeric, dots, hyphens, and underscores
    if [[ ! "$tag" =~ ^[a-zA-Z0-9._-]+$ ]]; then
        log_error "Invalid image tag format: $tag"
        return 1
    fi
    return 0
}

# AWS account validation
validate_aws_account() {
    local expected_account="${EXPECTED_ACCOUNT_ID:-738983679064}"
    
    if [ -z "$AWS_ACCOUNT_ID" ]; then
        log_error "Cannot determine AWS account ID. Please check your AWS credentials"
        return 1
    fi
    
    if [ "$AWS_ACCOUNT_ID" != "$expected_account" ]; then
        log_error "Wrong AWS account. Expected: $expected_account, Got: $AWS_ACCOUNT_ID"
        log_error "Set EXPECTED_ACCOUNT_ID environment variable to override"
        return 1
    fi
    
    log_success "AWS account validated: $AWS_ACCOUNT_ID"
    return 0
}

# Get service configuration
get_service_port() {
    local service=$1
    local config=$(get_service_config "$service")
    echo "$config" | cut -d: -f1
}

get_service_egress() {
    local service=$1
    local config=$(get_service_config "$service")
    echo "$config" | cut -d: -f2
}

get_service_cpu() {
    local service=$1
    local config=$(get_service_config "$service")
    echo "$config" | cut -d: -f3
}

get_service_memory() {
    local service=$1
    local config=$(get_service_config "$service")
    echo "$config" | cut -d: -f4
}

# Prerequisites checking
check_prerequisites() {
    log_info "Checking prerequisites..."
    
    # Check required commands
    local required_commands=("aws" "docker" "jq")
    for cmd in "${required_commands[@]}"; do
        if ! command -v "$cmd" &> /dev/null; then
            log_error "$cmd is not installed or not in PATH"
            return 1
        fi
    done
    
    # Check AWS CLI login
    if ! aws sts get-caller-identity &> /dev/null; then
        log_error "Not logged in to AWS. Run 'aws configure' first"
        return 1
    fi
    
    # Validate AWS account
    if ! validate_aws_account; then
        return 1
    fi
    
    # Validate environment
    if ! validate_environment "$ENVIRONMENT"; then
        return 1
    fi
    
    # Validate region
    if ! validate_aws_region "$AWS_REGION"; then
        return 1
    fi
    
    log_success "Prerequisites check passed"
    return 0
}

# ECR operations
login_to_ecr() {
    log_info "Logging in to ECR..."
    local ecr_registry="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
    
    if ! aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$ecr_registry"; then
        log_error "Failed to login to ECR"
        return 1
    fi
    
    log_success "ECR login successful"
    return 0
}

create_ecr_repository() {
    local repo_name=$1
    
    if aws ecr describe-repositories --repository-names "$repo_name" --region "$AWS_REGION" &> /dev/null; then
        log_info "ECR repository $repo_name already exists"
        return 0
    fi
    
    log_info "Creating ECR repository: $repo_name"
    if ! aws ecr create-repository \
        --repository-name "$repo_name" \
        --region "$AWS_REGION" \
        --image-scanning-configuration scanOnPush=true \
        --encryption-configuration encryptionType=AES256; then
        log_error "Failed to create ECR repository: $repo_name"
        return 1
    fi
    
    return 0
}

# Service operations with exponential backoff
wait_for_service_status() {
    local service_name=$1
    local expected_status=$2
    local max_attempts=${3:-20}
    local base_delay=${4:-30}
    
    log_info "Waiting for service $service_name to reach status: $expected_status"
    
    local attempt=1
    local delay=$base_delay
    
    while [ $attempt -le $max_attempts ]; do
        local service_arn
        service_arn=$(aws apprunner list-services \
            --region "$AWS_REGION" \
            --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" \
            --output text 2>/dev/null)
        
        if [ -z "$service_arn" ]; then
            log_error "Service $service_name not found"
            return 1
        fi
        
        local current_status
        current_status=$(aws apprunner describe-service \
            --service-arn "$service_arn" \
            --region "$AWS_REGION" \
            --query 'Service.Status' \
            --output text 2>/dev/null)
        
        if [ "$current_status" = "$expected_status" ]; then
            log_success "Service $service_name is $expected_status"
            return 0
        elif [[ "$current_status" == *"FAILED"* ]]; then
            log_error "Service $service_name failed with status: $current_status"
            return 1
        fi
        
        log_info "Service $service_name status: $current_status (attempt $attempt/$max_attempts)"
        
        # Exponential backoff with jitter
        sleep $((delay + RANDOM % 10))
        delay=$((delay * 2))
        if [ $delay -gt 300 ]; then
            delay=300  # Cap at 5 minutes
        fi
        
        ((attempt++))
    done
    
    log_error "Service $service_name did not reach $expected_status status within expected time"
    return 1
}

get_service_url() {
    local service_name=$1
    
    local service_arn
    service_arn=$(aws apprunner list-services \
        --region "$AWS_REGION" \
        --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" \
        --output text 2>/dev/null)
    
    if [ -z "$service_arn" ]; then
        log_error "Service $service_name not found"
        return 1
    fi
    
    aws apprunner describe-service \
        --service-arn "$service_arn" \
        --region "$AWS_REGION" \
        --query 'Service.ServiceUrl' \
        --output text 2>/dev/null
}

# CloudFormation operations
get_stack_output() {
    local stack_name=$1
    local output_key=$2
    
    aws cloudformation describe-stacks \
        --stack-name "$stack_name" \
        --region "$AWS_REGION" \
        --query "Stacks[0].Outputs[?OutputKey=='$output_key'].OutputValue" \
        --output text 2>/dev/null
}

# Secret management
get_openai_api_key() {
    # Try environment variable first
    if [ -n "$OPENAI_API_KEY" ]; then
        echo "$OPENAI_API_KEY"
        return 0
    fi
    
    # Try AWS Secrets Manager
    local secret_name="${ENVIRONMENT}-openai-api-key"
    local api_key
    
    api_key=$(aws secretsmanager get-secret-value \
        --secret-id "$secret_name" \
        --region "$AWS_REGION" \
        --query 'SecretString' \
        --output text 2>/dev/null || echo "")
    
    if [ -n "$api_key" ]; then
        echo "$api_key"
        return 0
    fi
    
    log_error "OPENAI_API_KEY not found in environment or AWS Secrets Manager"
    log_error "Set OPENAI_API_KEY environment variable or create secret: $secret_name"
    return 1
}

# Safe command execution
safe_aws_command() {
    local description=$1
    shift
    
    log_info "$description"
    
    if ! "$@"; then
        log_error "Failed: $description"
        return 1
    fi
    
    return 0
}

# Display script header
display_header() {
    local script_name=$1
    local version=${2:-"2.0"}
    
    echo ""
    echo "========================================"
    echo "A2A Agents - $script_name"
    echo "Version: $version"
    echo "Environment: $ENVIRONMENT"
    echo "AWS Region: $AWS_REGION"
    echo "AWS Account: $AWS_ACCOUNT_ID"
    echo "========================================"
    echo ""
}

# Validate this library is being sourced correctly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    log_error "This script should be sourced, not executed directly"
    exit 1
fi