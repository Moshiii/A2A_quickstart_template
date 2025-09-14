#!/bin/bash

# A2A Agents Deployment Validation Script
# This script validates that all services are deployed and functioning correctly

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

# Check if service is running
check_service_status() {
    local service_name=$1
    log_info "Checking service: $service_name"
    
    # Get service ARN
    local service_arn=$(aws apprunner list-services \
        --region "$AWS_REGION" \
        --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" \
        --output text)
    
    if [ -z "$service_arn" ]; then
        log_error "Service $service_name not found"
        return 1
    fi
    
    # Get service status
    local status=$(aws apprunner describe-service \
        --service-arn "$service_arn" \
        --region "$AWS_REGION" \
        --query 'Service.Status' \
        --output text)
    
    if [ "$status" = "RUNNING" ]; then
        log_success "Service $service_name is RUNNING"
        return 0
    else
        log_error "Service $service_name status: $status"
        return 1
    fi
}

# Test service health endpoint
test_service_health() {
    local service_name=$1
    local service_url=$2
    
    log_info "Testing health endpoint for $service_name"
    
    # Prefer REST health for MCP Server, agent-card for agents
    local path="/.well-known/agent-card.json"
    if [[ "$service_name" == "MCP Server" ]]; then
        path="/v1/health"
    fi
    local response=$(curl -s -o /dev/null -w "%{http_code}" "https://$service_url$path" 2>/dev/null || echo "000")
    
    if [ "$response" = "200" ]; then
        log_success "$service_name health check passed (HTTP $response)"
        
        return 0
    else
        log_error "$service_name health check failed (HTTP $response)"
        return 1
    fi
}

# Test inter-service communication
test_inter_service_communication() {
    local mcp_url=$1
    
    log_info "Testing inter-service communication via MCP REST API"
    
    # List agents
    local agents=$(curl -s "https://$mcp_url/v1/agents" 2>/dev/null || echo "[]")
    if [ "$agents" = "[]" ]; then
        log_error "No agents discovered by MCP server"
        return 1
    else
        log_success "MCP server returned agents"
    fi
    
    # Invoke each agent with a simple query
    for agent_name in $(echo "$agents" | jq -r '.[].name' 2>/dev/null); do
        local payload=$(jq -n --arg name "$agent_name" --arg q "health check" '{agent_name:$name, agent_inputs:{query:$q}}')
        local code=$(curl -s -o /dev/null -w "%{http_code}" -X POST -H "Content-Type: application/json" -d "$payload" "https://$mcp_url/v1/invoke" 2>/dev/null || echo "000")
        if [ "$code" = "200" ]; then
            log_success "Invoke succeeded for agent: $agent_name"
        else
            log_warning "Invoke failed for agent: $agent_name (HTTP $code)"
        fi
    done
    
    return 0
}

# Check CloudFormation stacks
check_cloudformation_stacks() {
    log_info "Checking CloudFormation stacks..."
    
    # Check VPC stack
    local vpc_stack_status=$(aws cloudformation describe-stacks \
        --stack-name "${ENVIRONMENT}-a2a-agents-vpc" \
        --region "$AWS_REGION" \
        --query 'Stacks[0].StackStatus' \
        --output text 2>/dev/null || echo "NOT_FOUND")
    
    if [[ "$vpc_stack_status" == *"COMPLETE"* ]]; then
        log_success "VPC stack is deployed: $vpc_stack_status"
    else
        log_error "VPC stack status: $vpc_stack_status"
        return 1
    fi
    
    # Check monitoring stack
    local monitoring_stack_status=$(aws cloudformation describe-stacks \
        --stack-name "${ENVIRONMENT}-a2a-agents-monitoring" \
        --region "$AWS_REGION" \
        --query 'Stacks[0].StackStatus' \
        --output text 2>/dev/null || echo "NOT_FOUND")
    
    if [[ "$monitoring_stack_status" == *"COMPLETE"* ]]; then
        log_success "Monitoring stack is deployed: $monitoring_stack_status"
    else
        log_warning "Monitoring stack status: $monitoring_stack_status"
    fi
    
    return 0
}

# Check VPC connector
check_vpc_connector() {
    log_info "Checking VPC connector..."
    
    local vpc_connector_arn=$(aws cloudformation describe-stacks \
        --stack-name "${ENVIRONMENT}-a2a-agents-vpc" \
        --region "$AWS_REGION" \
        --query 'Stacks[0].Outputs[?OutputKey==`VPCConnectorArn`].OutputValue' \
        --output text 2>/dev/null)
    
    if [ ! -z "$vpc_connector_arn" ]; then
        log_success "VPC connector found: $vpc_connector_arn"
        
        # Check VPC connector status
        local connector_status=$(aws apprunner describe-vpc-connector \
            --vpc-connector-arn "$vpc_connector_arn" \
            --region "$AWS_REGION" \
            --query 'VpcConnector.Status' \
            --output text 2>/dev/null || echo "NOT_FOUND")
        
        if [ "$connector_status" = "ACTIVE" ]; then
            log_success "VPC connector is ACTIVE"
        else
            log_error "VPC connector status: $connector_status"
            return 1
        fi
    else
        log_error "VPC connector not found"
        return 1
    fi
    
    return 0
}

# Check ECR repositories
check_ecr_repositories() {
    log_info "Checking ECR repositories..."
    
    local repositories=("mcp-server" "openai-agent" "trending-agent" "analyzer-agent")
    local all_exist=true
    
    for repo in "${repositories[@]}"; do
        if aws ecr describe-repositories --repository-names "$repo" --region "$AWS_REGION" &> /dev/null; then
            # Check if image exists
            local image_count=$(aws ecr list-images \
                --repository-name "$repo" \
                --region "$AWS_REGION" \
                --query 'length(imageIds)' \
                --output text)
            
            if [ "$image_count" -gt 0 ]; then
                log_success "ECR repository $repo exists with $image_count image(s)"
            else
                log_warning "ECR repository $repo exists but has no images"
            fi
        else
            log_error "ECR repository $repo not found"
            all_exist=false
        fi
    done
    
    if [ "$all_exist" = true ]; then
        return 0
    else
        return 1
    fi
}

# Check CloudWatch alarms
check_cloudwatch_alarms() {
    log_info "Checking CloudWatch alarms..."
    
    local alarms=$(aws cloudwatch describe-alarms \
        --alarm-name-prefix "${ENVIRONMENT}-" \
        --region "$AWS_REGION" \
        --query 'MetricAlarms[].AlarmName' \
        --output text)
    
    if [ ! -z "$alarms" ]; then
        log_success "CloudWatch alarms configured:"
        for alarm in $alarms; do
            local state=$(aws cloudwatch describe-alarms \
                --alarm-names "$alarm" \
                --region "$AWS_REGION" \
                --query 'MetricAlarms[0].StateValue' \
                --output text)
            log_info "  - $alarm: $state"
        done
    else
        log_warning "No CloudWatch alarms found"
    fi
    
    return 0
}

# Main validation function
main() {
    log_info "Starting deployment validation..."
    log_info "Environment: $ENVIRONMENT"
    log_info "AWS Region: $AWS_REGION"
    log_info "AWS Account: $AWS_ACCOUNT_ID"
    
    local validation_failed=false
    
    # Check CloudFormation stacks
    if ! check_cloudformation_stacks; then
        validation_failed=true
    fi
    
    # Check VPC connector
    if ! check_vpc_connector; then
        validation_failed=true
    fi
    
    # Check ECR repositories
    if ! check_ecr_repositories; then
        validation_failed=true
    fi
    
    # Check service status
    local services=("${ENVIRONMENT}-mcp-server" "${ENVIRONMENT}-trending-agent" "${ENVIRONMENT}-analyzer-agent" "${ENVIRONMENT}-openai-agent")
    for service in "${services[@]}"; do
        if ! check_service_status "$service"; then
            validation_failed=true
        fi
    done
    
    # Get service URLs
    log_info "Getting service URLs..."
    local mcp_url=$(aws apprunner describe-service \
        --service-arn "$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='${ENVIRONMENT}-mcp-server'].ServiceArn" --output text)" \
        --region "$AWS_REGION" \
        --query 'Service.ServiceUrl' \
        --output text 2>/dev/null)
    
    local trending_url=$(aws apprunner describe-service \
        --service-arn "$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='${ENVIRONMENT}-trending-agent'].ServiceArn" --output text)" \
        --region "$AWS_REGION" \
        --query 'Service.ServiceUrl' \
        --output text 2>/dev/null)
    
    local analyzer_url=$(aws apprunner describe-service \
        --service-arn "$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='${ENVIRONMENT}-analyzer-agent'].ServiceArn" --output text)" \
        --region "$AWS_REGION" \
        --query 'Service.ServiceUrl' \
        --output text 2>/dev/null)
    
    local openai_url=$(aws apprunner describe-service \
        --service-arn "$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='${ENVIRONMENT}-openai-agent'].ServiceArn" --output text)" \
        --region "$AWS_REGION" \
        --query 'Service.ServiceUrl' \
        --output text 2>/dev/null)
    
    # Test MCP server REST health
    if [ ! -z "$mcp_url" ]; then
        if ! test_service_health "MCP Server" "$mcp_url"; then
            validation_failed=true
        fi
    fi
    
    # Test inter-service communication
    if [ ! -z "$mcp_url" ]; then
        if ! test_inter_service_communication "$mcp_url"; then
            log_warning "Inter-service communication tests failed"
        fi
    fi
    
    # Check CloudWatch alarms
    check_cloudwatch_alarms
    
    # Final report
    echo ""
    echo "========================================"
    echo "Validation Summary"
    echo "========================================"
    
    if [ "$validation_failed" = true ]; then
        log_error "Deployment validation FAILED"
        echo ""
        echo "Please check the errors above and run:"
        echo "  ./scripts/deploy.sh"
        echo ""
        exit 1
    else
        log_success "Deployment validation PASSED"
        echo ""
        echo "Service URLs:"
        echo "  MCP Server (Public): https://$mcp_url"
        echo "  Trending (Private): https://$trending_url"
        echo "  Analyzer (Private): https://$analyzer_url"
        echo "  OpenAI (Private): https://$openai_url"
        echo ""
        echo "Test the deployment:"
        echo "  curl https://$mcp_url/v1/agents"
        echo ""
    fi
}

# Run main function
main "$@"