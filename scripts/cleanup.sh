#!/bin/bash

# A2A Agents AWS App Runner Cleanup Script
# This script removes all deployed resources

set -e

# Configuration
ENVIRONMENT=${ENVIRONMENT:-prod}
AWS_REGION=${AWS_REGION:-us-east-1}
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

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

# Delete App Runner services
delete_app_runner_services() {
    log_info "Deleting App Runner services..."
    
    local services=("${ENVIRONMENT}-mcp-server" "${ENVIRONMENT}-host-agent" "${ENVIRONMENT}-analyzer-agent" "${ENVIRONMENT}-trending-agent")
    
    for service in "${services[@]}"; do
        log_info "Deleting service: $service"
        
        # Get service ARN
        local service_arn=$(aws apprunner list-services \
            --region "$AWS_REGION" \
            --query "ServiceSummaryList[?ServiceName=='$service'].ServiceArn" \
            --output text)
        
        if [ -n "$service_arn" ] && [ "$service_arn" != "None" ]; then
            aws apprunner delete-service \
                --service-arn "$service_arn" \
                --region "$AWS_REGION"
            
            log_info "Waiting for service $service to be deleted..."
            aws apprunner wait service-deleted \
                --service-arn "$service_arn" \
                --region "$AWS_REGION"
            
            log_success "Service $service deleted"
        else
            log_warning "Service $service not found"
        fi
    done
}

# Delete ECR repositories
delete_ecr_repositories() {
    log_info "Deleting ECR repositories..."
    
    local repositories=("mcp-server" "host-agent" "trending-agent" "analyzer-agent")
    
    for repo in "${repositories[@]}"; do
        log_info "Deleting ECR repository: $repo"
        
        # Delete all images first
        aws ecr list-images \
            --repository-name "$repo" \
            --region "$AWS_REGION" \
            --query 'imageIds[*]' \
            --output json | \
        aws ecr batch-delete-image \
            --repository-name "$repo" \
            --region "$AWS_REGION" \
            --image-ids file:///dev/stdin 2>/dev/null || true
        
        # Delete repository
        aws ecr delete-repository \
            --repository-name "$repo" \
            --region "$AWS_REGION" \
            --force 2>/dev/null || log_warning "Repository $repo not found or already deleted"
        
        log_success "ECR repository $repo deleted"
    done
}

# Delete VPC infrastructure
delete_vpc_infrastructure() {
    log_info "Deleting VPC infrastructure..."
    
    local stack_name="${ENVIRONMENT}-a2a-agents-vpc"
    
    if aws cloudformation describe-stacks --stack-name "$stack_name" --region "$AWS_REGION" &> /dev/null; then
        aws cloudformation delete-stack \
            --stack-name "$stack_name" \
            --region "$AWS_REGION"
        
        log_info "Waiting for VPC stack to be deleted..."
        aws cloudformation wait stack-delete-complete \
            --stack-name "$stack_name" \
            --region "$AWS_REGION"
        
        log_success "VPC infrastructure deleted"
    else
        log_warning "VPC stack not found"
    fi
}

# Clean up local files
cleanup_local_files() {
    log_info "Cleaning up local files..."
    
    # Remove deployment URLs file
    if [ -f "deployment-urls.txt" ]; then
        rm deployment-urls.txt
        log_success "Removed deployment-urls.txt"
    fi
    
    # Remove temporary files
    rm -f /tmp/*-apprunner.yaml
    rm -f /tmp/*-service.json
    
    log_success "Local files cleaned up"
}

# Main cleanup function
main() {
    log_warning "This will delete ALL A2A Agents resources!"
    read -p "Are you sure you want to continue? (yes/no): " confirm
    
    if [ "$confirm" != "yes" ]; then
        log_info "Cleanup cancelled"
        exit 0
    fi
    
    log_info "Starting cleanup..."
    log_info "Environment: $ENVIRONMENT"
    log_info "AWS Region: $AWS_REGION"
    log_info "AWS Account: $AWS_ACCOUNT_ID"
    
    # Delete App Runner services
    delete_app_runner_services
    
    # Delete ECR repositories
    delete_ecr_repositories
    
    # Delete VPC infrastructure
    delete_vpc_infrastructure
    
    # Clean up local files
    cleanup_local_files
    
    log_success "Cleanup completed successfully!"
}

# Run main function
main "$@"
