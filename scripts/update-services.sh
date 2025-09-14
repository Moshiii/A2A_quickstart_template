#!/bin/bash

# A2A Agents Service Update Script
# This script updates existing App Runner services with new configurations or images

set -e

# Configuration
ENVIRONMENT=${ENVIRONMENT:-prod}
AWS_REGION=${AWS_REGION:-us-east-1}
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"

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

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Usage function
usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  -s, --service SERVICE    Update specific service (mcp-server|openai-agent|trending-agent|analyzer-agent|all)"
    echo "  -i, --image-only         Only update Docker images"
    echo "  -c, --config-only        Only update service configuration"
    echo "  -e, --environment ENV    Environment (dev|staging|prod) [default: prod]"
    echo "  -r, --region REGION      AWS region [default: us-east-1]"
    echo "  -h, --help              Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0 --service mcp-server                # Update only MCP server"
    echo "  $0 --service all --image-only          # Update all services with new images"
    echo "  $0 --service trending-agent --config-only  # Update trending agent configuration"
    exit 0
}

# Parse arguments
SERVICE="all"
IMAGE_ONLY=false
CONFIG_ONLY=false

while [[ $# -gt 0 ]]; do
    case $1 in
        -s|--service)
            SERVICE="$2"
            shift 2
            ;;
        -i|--image-only)
            IMAGE_ONLY=true
            shift
            ;;
        -c|--config-only)
            CONFIG_ONLY=true
            shift
            ;;
        -e|--environment)
            ENVIRONMENT="$2"
            shift 2
            ;;
        -r|--region)
            AWS_REGION="$2"
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            log_error "Unknown option: $1"
            usage
            ;;
    esac
done

# Validate options
if [ "$IMAGE_ONLY" = true ] && [ "$CONFIG_ONLY" = true ]; then
    log_error "Cannot use both --image-only and --config-only"
    exit 1
fi

# Build and push Docker image
build_and_push_image() {
    local agent_name=$1
    local agent_dir=$2
    
    log_info "Building and pushing $agent_name..."
    
    # Build image
    docker build -t "$agent_name" "$agent_dir"
    
    # Tag for ECR
    docker tag "$agent_name:latest" "$ECR_REGISTRY/$agent_name:latest"
    
    # Push to ECR
    docker push "$ECR_REGISTRY/$agent_name:latest"
    
    log_success "$agent_name image pushed to ECR"
}

# Update App Runner service
update_app_runner_service() {
    local service_name=$1
    local agent_name=$2
    local update_image=$3
    local update_config=$4
    
    log_info "Updating App Runner service: $service_name"
    
    # Get service ARN
    local service_arn=$(aws apprunner list-services \
        --region "$AWS_REGION" \
        --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" \
        --output text)
    
    if [ -z "$service_arn" ]; then
        log_error "Service $service_name not found"
        return 1
    fi
    
    # Get current service configuration
    local current_config=$(aws apprunner describe-service \
        --service-arn "$service_arn" \
        --region "$AWS_REGION")
    
    local current_status=$(echo "$current_config" | jq -r '.Service.Status')
    
    if [ "$current_status" != "RUNNING" ]; then
        log_warning "Service $service_name is not in RUNNING state (current: $current_status)"
        read -p "Continue with update? (y/n) " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log_info "Skipping $service_name"
            return 0
        fi
    fi
    
    # Prepare update command
    local update_cmd="aws apprunner update-service --service-arn \"$service_arn\" --region \"$AWS_REGION\""
    
    # Add source configuration if updating image
    if [ "$update_image" = true ]; then
        log_info "Updating image for $service_name"
        
        # Get current port from configuration
        local port=$(echo "$current_config" | jq -r '.Service.SourceConfiguration.ImageRepository.ImageConfiguration.Port')
        
        update_cmd="$update_cmd --source-configuration '{
            \"ImageRepository\": {
                \"ImageIdentifier\": \"${ECR_REGISTRY}/${agent_name}:latest\",
                \"ImageConfiguration\": {
                    \"Port\": \"${port}\",
                    \"RuntimeEnvironmentVariables\": {
                        \"PORT\": \"${port}\",
                        \"OPENAI_API_KEY\": \"${OPENAI_API_KEY:-from-secrets}\",
                        \"ENVIRONMENT\": \"${ENVIRONMENT}\",
                        \"AWS_REGION\": \"${AWS_REGION}\"
                    }
                },
                \"ImageRepositoryType\": \"ECR\"
            },
            \"AutoDeploymentsEnabled\": true
        }'"
    fi
    
    # Add instance configuration if updating config
    if [ "$update_config" = true ]; then
        log_info "Updating configuration for $service_name"
        
        # Determine instance size based on service type
        local cpu="0.5 vCPU"
        local memory="1 GB"
        
        if [[ "$service_name" == *"client"* ]]; then
            cpu="0.5 vCPU"
            memory="1 GB"
        fi
        
        update_cmd="$update_cmd --instance-configuration '{
            \"Cpu\": \"$cpu\",
            \"Memory\": \"$memory\"
        }'"
        
        # Add auto-scaling configuration
        update_cmd="$update_cmd --auto-scaling-configuration-arn \"arn:aws:apprunner:${AWS_REGION}:${AWS_ACCOUNT_ID}:autoscalingconfiguration/DefaultConfiguration/1/00000000000000000000000000000001\""
    fi
    
    # Execute update
    eval "$update_cmd" > "/tmp/${service_name}-update.json"
    
    log_success "Update initiated for $service_name"
    
    # Wait for update to complete
    log_info "Waiting for $service_name update to complete..."
    local max_attempts=30
    local attempt=1
    
    while [ $attempt -le $max_attempts ]; do
        local status=$(aws apprunner describe-service \
            --service-arn "$service_arn" \
            --region "$AWS_REGION" \
            --query 'Service.Status' \
            --output text)
        
        if [ "$status" = "RUNNING" ]; then
            log_success "Service $service_name update completed"
            return 0
        elif [ "$status" = "OPERATION_IN_PROGRESS" ]; then
            log_info "Update in progress for $service_name (attempt $attempt/$max_attempts)"
        else
            log_warning "Service $service_name status: $status"
        fi
        
        sleep 30
        ((attempt++))
    done
    
    log_error "Service $service_name update did not complete within expected time"
    return 1
}

# Update services
update_services() {
    local services_to_update=()
    
    case "$SERVICE" in
        all)
            services_to_update=("mcp-server" "openai-agent" "trending-agent" "analyzer-agent")
            ;;
        mcp-server|openai-agent|trending-agent|analyzer-agent)
            services_to_update=("$SERVICE")
            ;;
        *)
            log_error "Invalid service: $SERVICE"
            usage
            ;;
    esac
    
    # Determine what to update
    local update_image=true
    local update_config=true
    
    if [ "$IMAGE_ONLY" = true ]; then
        update_config=false
    elif [ "$CONFIG_ONLY" = true ]; then
        update_image=false
    fi
    
    # Login to ECR if updating images
    if [ "$update_image" = true ]; then
        log_info "Logging in to ECR..."
        aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$ECR_REGISTRY"
        log_success "ECR login successful"
    fi
    
    # Update each service
    local failed_updates=()
    
    for agent in "${services_to_update[@]}"; do
        local service_name="${ENVIRONMENT}-${agent}"
        
        # Build and push image if needed
        if [ "$update_image" = true ]; then
            if ! build_and_push_image "$agent" "$agent"; then
                log_error "Failed to build/push image for $agent"
                failed_updates+=("$agent")
                continue
            fi
        fi
        
        # Update App Runner service
        if ! update_app_runner_service "$service_name" "$agent" "$update_image" "$update_config"; then
            log_error "Failed to update service $service_name"
            failed_updates+=("$agent")
        fi
    done
    
    # Summary
    echo ""
    echo "========================================"
    echo "Update Summary"
    echo "========================================"
    
    if [ ${#failed_updates[@]} -eq 0 ]; then
        log_success "All services updated successfully"
        
        # Run validation
        log_info "Running deployment validation..."
        if [ -f "./scripts/validate-deployment.sh" ]; then
            ./scripts/validate-deployment.sh
        else
            log_warning "Validation script not found"
        fi
    else
        log_error "Failed to update the following services:"
        for service in "${failed_updates[@]}"; do
            echo "  - $service"
        done
        exit 1
    fi
}

# Main function
main() {
    log_info "Starting service update..."
    log_info "Environment: $ENVIRONMENT"
    log_info "AWS Region: $AWS_REGION"
    log_info "AWS Account: $AWS_ACCOUNT_ID"
    log_info "Service(s): $SERVICE"
    
    if [ "$IMAGE_ONLY" = true ]; then
        log_info "Mode: Image update only"
    elif [ "$CONFIG_ONLY" = true ]; then
        log_info "Mode: Configuration update only"
    else
        log_info "Mode: Full update (image and configuration)"
    fi
    
    # Update services
    update_services
}

# Run main function
main "$@"