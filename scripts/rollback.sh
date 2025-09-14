#!/bin/bash

# A2A Agents Rollback Script
# This script provides emergency rollback procedures for App Runner services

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
    echo "  -s, --service SERVICE    Rollback specific service (mcp-server|openai-agent|trending-agent|analyzer-agent|all)"
    echo "  -t, --tag TAG           ECR image tag to rollback to (default: previous)"
    echo "  -f, --force             Force rollback without confirmation"
    echo "  -d, --delete            Delete services instead of rollback"
    echo "  -e, --environment ENV   Environment (dev|staging|prod) [default: prod]"
    echo "  -r, --region REGION     AWS region [default: us-east-1]"
    echo "  -h, --help             Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0 --service mcp-server                # Rollback MCP server to previous version"
    echo "  $0 --service all --tag v1.0.0         # Rollback all services to v1.0.0"
    echo "  $0 --service trending-agent --delete   # Delete trending agent service"
    echo "  $0 --service all --force              # Force rollback all services"
    exit 0
}

# Parse arguments
SERVICE="all"
TAG="previous"
FORCE=false
DELETE=false

while [[ $# -gt 0 ]]; do
    case $1 in
        -s|--service)
            SERVICE="$2"
            shift 2
            ;;
        -t|--tag)
            TAG="$2"
            shift 2
            ;;
        -f|--force)
            FORCE=true
            shift
            ;;
        -d|--delete)
            DELETE=true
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

# Get previous image tag
get_previous_image_tag() {
    local repository=$1
    
    log_info "Getting previous image tag for $repository"
    
    # Get list of image tags sorted by push time
    local tags=$(aws ecr describe-images \
        --repository-name "$repository" \
        --region "$AWS_REGION" \
        --query 'sort_by(imageDetails,&imagePushedAt)[*].imageTags[0]' \
        --output text)
    
    # Get the second-to-last tag (previous version)
    local previous_tag=$(echo "$tags" | tail -2 | head -1)
    
    if [ -z "$previous_tag" ]; then
        log_error "No previous image found for $repository"
        return 1
    fi
    
    echo "$previous_tag"
}

# Rollback App Runner service
rollback_service() {
    local service_name=$1
    local agent_name=$2
    local image_tag=$3
    
    log_info "Rolling back service: $service_name to tag: $image_tag"
    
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
    local current_image=$(echo "$current_config" | jq -r '.Service.SourceConfiguration.ImageRepository.ImageIdentifier')
    local port=$(echo "$current_config" | jq -r '.Service.SourceConfiguration.ImageRepository.ImageConfiguration.Port')
    
    log_info "Current status: $current_status"
    log_info "Current image: $current_image"
    log_info "Rolling back to: ${ECR_REGISTRY}/${agent_name}:${image_tag}"
    
    # Confirm rollback
    if [ "$FORCE" = false ]; then
        read -p "Confirm rollback of $service_name? (y/n) " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log_info "Rollback cancelled for $service_name"
            return 0
        fi
    fi
    
    # Perform rollback
    aws apprunner update-service \
        --service-arn "$service_arn" \
        --source-configuration "{
            \"ImageRepository\": {
                \"ImageIdentifier\": \"${ECR_REGISTRY}/${agent_name}:${image_tag}\",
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
        }" \
        --region "$AWS_REGION" > "/tmp/${service_name}-rollback.json"
    
    log_success "Rollback initiated for $service_name"
    
    # Wait for rollback to complete
    log_info "Waiting for rollback to complete..."
    local max_attempts=30
    local attempt=1
    
    while [ $attempt -le $max_attempts ]; do
        local status=$(aws apprunner describe-service \
            --service-arn "$service_arn" \
            --region "$AWS_REGION" \
            --query 'Service.Status' \
            --output text)
        
        if [ "$status" = "RUNNING" ]; then
            log_success "Rollback completed for $service_name"
            return 0
        elif [ "$status" = "OPERATION_IN_PROGRESS" ]; then
            log_info "Rollback in progress (attempt $attempt/$max_attempts)"
        else
            log_warning "Service status: $status"
        fi
        
        sleep 30
        ((attempt++))
    done
    
    log_error "Rollback did not complete within expected time"
    return 1
}

# Delete App Runner service
delete_service() {
    local service_name=$1
    
    log_warning "Deleting service: $service_name"
    
    # Get service ARN
    local service_arn=$(aws apprunner list-services \
        --region "$AWS_REGION" \
        --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" \
        --output text)
    
    if [ -z "$service_arn" ]; then
        log_error "Service $service_name not found"
        return 1
    fi
    
    # Confirm deletion
    if [ "$FORCE" = false ]; then
        read -p "⚠️  Confirm DELETION of $service_name? This cannot be undone! (yes/no) " -r
        if [[ ! "$REPLY" == "yes" ]]; then
            log_info "Deletion cancelled for $service_name"
            return 0
        fi
    fi
    
    # Delete service
    aws apprunner delete-service \
        --service-arn "$service_arn" \
        --region "$AWS_REGION"
    
    log_success "Deletion initiated for $service_name"
    
    # Wait for deletion
    log_info "Waiting for deletion to complete..."
    aws apprunner wait service-deleted \
        --service-arn "$service_arn" \
        --region "$AWS_REGION" 2>/dev/null || true
    
    log_success "Service $service_name deleted"
}

# Delete CloudFormation stacks
delete_stacks() {
    log_warning "Deleting CloudFormation stacks..."
    
    # Confirm deletion
    if [ "$FORCE" = false ]; then
        read -p "⚠️  Confirm DELETION of all CloudFormation stacks? This will remove VPC and monitoring! (yes/no) " -r
        if [[ ! "$REPLY" == "yes" ]]; then
            log_info "Stack deletion cancelled"
            return 0
        fi
    fi
    
    # Delete monitoring stack first
    local monitoring_stack="${ENVIRONMENT}-a2a-agents-monitoring"
    if aws cloudformation describe-stacks --stack-name "$monitoring_stack" --region "$AWS_REGION" &> /dev/null; then
        log_info "Deleting monitoring stack: $monitoring_stack"
        aws cloudformation delete-stack \
            --stack-name "$monitoring_stack" \
            --region "$AWS_REGION"
        
        log_info "Waiting for monitoring stack deletion..."
        aws cloudformation wait stack-delete-complete \
            --stack-name "$monitoring_stack" \
            --region "$AWS_REGION" || true
    fi
    
    # Delete VPC stack
    local vpc_stack="${ENVIRONMENT}-a2a-agents-vpc"
    if aws cloudformation describe-stacks --stack-name "$vpc_stack" --region "$AWS_REGION" &> /dev/null; then
        log_info "Deleting VPC stack: $vpc_stack"
        aws cloudformation delete-stack \
            --stack-name "$vpc_stack" \
            --region "$AWS_REGION"
        
        log_info "Waiting for VPC stack deletion..."
        aws cloudformation wait stack-delete-complete \
            --stack-name "$vpc_stack" \
            --region "$AWS_REGION" || true
    fi
    
    log_success "CloudFormation stacks deleted"
}

# Main rollback function
main() {
    log_info "Starting rollback procedure..."
    log_info "Environment: $ENVIRONMENT"
    log_info "AWS Region: $AWS_REGION"
    log_info "AWS Account: $AWS_ACCOUNT_ID"
    
    if [ "$DELETE" = true ]; then
        log_warning "DELETE MODE - Services will be permanently removed!"
    else
        log_info "ROLLBACK MODE - Services will be rolled back to: $TAG"
    fi
    
    # Determine services to process
    local services_to_process=()
    
    case "$SERVICE" in
        all)
            services_to_process=("mcp-server" "openai-agent" "trending-agent" "analyzer-agent")
            ;;
        mcp-server|openai-agent|trending-agent|analyzer-agent)
            services_to_process=("$SERVICE")
            ;;
        *)
            log_error "Invalid service: $SERVICE"
            usage
            ;;
    esac
    
    # Process each service
    local failed_operations=()
    
    for agent in "${services_to_process[@]}"; do
        local service_name="${ENVIRONMENT}-${agent}"
        
        if [ "$DELETE" = true ]; then
            # Delete service
            if ! delete_service "$service_name"; then
                failed_operations+=("$agent")
            fi
        else
            # Rollback service
            local image_tag="$TAG"
            
            # Get previous tag if not specified
            if [ "$TAG" = "previous" ]; then
                image_tag=$(get_previous_image_tag "$agent")
                if [ -z "$image_tag" ]; then
                    log_error "Could not determine previous image tag for $agent"
                    failed_operations+=("$agent")
                    continue
                fi
            fi
            
            if ! rollback_service "$service_name" "$agent" "$image_tag"; then
                failed_operations+=("$agent")
            fi
        fi
    done
    
    # Delete stacks if deleting all services
    if [ "$DELETE" = true ] && [ "$SERVICE" = "all" ]; then
        delete_stacks
    fi
    
    # Summary
    echo ""
    echo "========================================"
    if [ "$DELETE" = true ]; then
        echo "Deletion Summary"
    else
        echo "Rollback Summary"
    fi
    echo "========================================"
    
    if [ ${#failed_operations[@]} -eq 0 ]; then
        if [ "$DELETE" = true ]; then
            log_success "All operations completed successfully"
        else
            log_success "All rollbacks completed successfully"
            
            # Run validation
            log_info "Running deployment validation..."
            if [ -f "./scripts/validate-deployment.sh" ]; then
                ./scripts/validate-deployment.sh
            fi
        fi
    else
        log_error "Failed operations:"
        for service in "${failed_operations[@]}"; do
            echo "  - $service"
        done
        exit 1
    fi
}

# Run main function
main "$@"