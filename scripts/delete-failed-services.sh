#!/bin/bash

# Script to delete failed App Runner services
# This script finds and deletes all services with CREATE_FAILED or DELETE_FAILED status

set -e

# Configuration
AWS_REGION=${AWS_REGION:-us-east-1}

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

# Function to delete failed services
delete_failed_services() {
    log_info "Checking for failed App Runner services..."
    
    # Get list of failed services
    local failed_services=$(aws apprunner list-services \
        --region "$AWS_REGION" \
        --query "ServiceSummaryList[?Status=='CREATE_FAILED' || Status=='DELETE_FAILED'].[ServiceName,ServiceArn,Status]" \
        --output text)
    
    if [ -z "$failed_services" ]; then
        log_success "No failed services found"
        return 0
    fi
    
    log_info "Found failed services:"
    echo "$failed_services" | while IFS=$'\t' read -r name arn status; do
        log_warning "  - $name ($status)"
    done
    
    echo ""
    read -p "Do you want to delete all failed services? (y/N): " -n 1 -r
    echo ""
    
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        log_info "Deletion cancelled"
        return 0
    fi
    
    # Delete each failed service
    echo "$failed_services" | while IFS=$'\t' read -r name arn status; do
        log_info "Deleting service: $name"
        
        if aws apprunner delete-service \
            --service-arn "$arn" \
            --region "$AWS_REGION" \
            --output json > /tmp/delete-${name}.json; then
            log_success "Delete initiated for: $name"
        else
            log_error "Failed to delete: $name"
        fi
    done
    
    log_info "Deletion commands sent. Services will be deleted in the background."
    log_info "Use 'aws apprunner list-services --region $AWS_REGION' to check status"
}

# Function to wait for deletions to complete
wait_for_deletions() {
    log_info "Waiting for service deletions to complete..."
    
    local max_attempts=30
    local attempt=1
    
    while [ $attempt -le $max_attempts ]; do
        local deleting_services=$(aws apprunner list-services \
            --region "$AWS_REGION" \
            --query "ServiceSummaryList[?Status=='OPERATION_IN_PROGRESS'].[ServiceName]" \
            --output text)
        
        if [ -z "$deleting_services" ]; then
            log_success "All services have been deleted"
            return 0
        fi
        
        log_info "Still deleting (attempt $attempt/$max_attempts): $deleting_services"
        sleep 10
        ((attempt++))
    done
    
    log_warning "Some services may still be deleting. Check manually with: aws apprunner list-services --region $AWS_REGION"
}

# Function to delete services by prefix
delete_services_by_prefix() {
    local prefix=$1
    
    if [ -z "$prefix" ]; then
        log_error "Usage: delete_services_by_prefix <prefix>"
        return 1
    fi
    
    log_info "Finding services with prefix: $prefix"
    
    local services=$(aws apprunner list-services \
        --region "$AWS_REGION" \
        --query "ServiceSummaryList[?starts_with(ServiceName, '$prefix')].[ServiceName,ServiceArn,Status]" \
        --output text)
    
    if [ -z "$services" ]; then
        log_success "No services found with prefix: $prefix"
        return 0
    fi
    
    log_info "Found services:"
    echo "$services" | while IFS=$'\t' read -r name arn status; do
        log_warning "  - $name ($status)"
    done
    
    echo ""
    read -p "Do you want to delete all services with prefix '$prefix'? (y/N): " -n 1 -r
    echo ""
    
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        log_info "Deletion cancelled"
        return 0
    fi
    
    # Delete each service
    echo "$services" | while IFS=$'\t' read -r name arn status; do
        log_info "Deleting service: $name"
        
        if aws apprunner delete-service \
            --service-arn "$arn" \
            --region "$AWS_REGION" \
            --output json > /tmp/delete-${name}.json; then
            log_success "Delete initiated for: $name"
        else
            log_error "Failed to delete: $name"
        fi
    done
    
    log_info "Deletion commands sent. Services will be deleted in the background."
}

# Main function
main() {
    case "${1:-failed}" in
        "failed")
            delete_failed_services
            ;;
        "prefix")
            if [ -z "$2" ]; then
                log_error "Usage: $0 prefix <prefix-name>"
                exit 1
            fi
            delete_services_by_prefix "$2"
            ;;
        "wait")
            wait_for_deletions
            ;;
        "help"|"-h"|"--help")
            echo "Usage: $0 [command] [options]"
            echo ""
            echo "Commands:"
            echo "  failed          Delete all services with CREATE_FAILED or DELETE_FAILED status (default)"
            echo "  prefix <name>   Delete all services starting with the given prefix"
            echo "  wait            Wait for ongoing deletions to complete"
            echo "  help            Show this help message"
            echo ""
            echo "Environment variables:"
            echo "  AWS_REGION      AWS region (default: us-east-1)"
            echo ""
            echo "Examples:"
            echo "  $0                    # Delete all failed services"
            echo "  $0 prefix prod        # Delete all services starting with 'prod'"
            echo "  $0 wait               # Wait for deletions to complete"
            ;;
        *)
            log_error "Unknown command: $1"
            log_info "Use '$0 help' for usage information"
            exit 1
            ;;
    esac
}

# Run main function
main "$@"