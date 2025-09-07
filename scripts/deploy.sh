#!/bin/bash

# A2A Agents AWS App Runner Deployment Script
# This script deploys all 4 agents to AWS App Runner with VPC configuration

set -e

# Configuration
ENVIRONMENT=${ENVIRONMENT:-prod}
AWS_REGION=${AWS_REGION:-us-east-1}
EXPECTED_ACCOUNT_ID="738983679064"
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
ALARM_EMAIL="team@isek.xyz"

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

# Check prerequisites
check_prerequisites() {
    log_info "Checking prerequisites..."
    
    # Check AWS CLI
    if ! command -v aws &> /dev/null; then
        log_error "AWS CLI is not installed"
        exit 1
    fi
    
    # Check Docker
    if ! command -v docker &> /dev/null; then
        log_error "Docker is not installed"
        exit 1
    fi
    
    # Check if logged in to AWS
    if ! aws sts get-caller-identity &> /dev/null; then
        log_error "Not logged in to AWS. Run 'aws configure' first"
        exit 1
    fi
    
    # Validate AWS account
    if [ "$AWS_ACCOUNT_ID" != "$EXPECTED_ACCOUNT_ID" ]; then
        log_error "Wrong AWS account. Expected: $EXPECTED_ACCOUNT_ID, Got: $AWS_ACCOUNT_ID"
        exit 1
    fi
    
    # Check if OpenAI API key is set
    if [ -z "$OPENAI_API_KEY" ]; then
        log_warning "OPENAI_API_KEY not set. Checking AWS Secrets Manager..."
        if ! aws secretsmanager get-secret-value --secret-id "${ENVIRONMENT}-openai-api-key" --region "$AWS_REGION" &> /dev/null; then
            log_error "OPENAI_API_KEY not found in environment or Secrets Manager"
            exit 1
        fi
        log_info "Will use OPENAI_API_KEY from AWS Secrets Manager"
    fi
    
    log_success "Prerequisites check passed"
}

# Create ECR repositories
create_ecr_repositories() {
    log_info "Creating ECR repositories..."
    
    local repositories=("trending-agent" "analyzer-agent" "host-agent" "client")
    
    for repo in "${repositories[@]}"; do
        if aws ecr describe-repositories --repository-names "$repo" --region "$AWS_REGION" &> /dev/null; then
            log_info "ECR repository $repo already exists"
        else
            log_info "Creating ECR repository: $repo"
            aws ecr create-repository \
                --repository-name "$repo" \
                --region "$AWS_REGION" \
                --image-scanning-configuration scanOnPush=true
        fi
    done
    
    log_success "ECR repositories ready"
}

# Login to ECR
login_ecr() {
    log_info "Logging in to ECR..."
    aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$ECR_REGISTRY"
    log_success "ECR login successful"
}

# Build and push Docker image
build_and_push_image() {
    local agent_name=$1
    local agent_dir=$2
    
    log_info "Building and pushing $agent_name..."
    
    # Build image
    docker build --platform linux/amd64 -t "$agent_name" "$agent_dir"
    
    # Tag for ECR
    docker tag "$agent_name:latest" "$ECR_REGISTRY/$agent_name:latest"
    
    # Push to ECR
    docker push "$ECR_REGISTRY/$agent_name:latest"
    
    log_success "$agent_name image pushed to ECR"
}

# Deploy VPC infrastructure
deploy_vpc() {
    log_info "Deploying VPC infrastructure..."
    
    local stack_name="${ENVIRONMENT}-a2a-agents-vpc"
    
    aws cloudformation deploy \
        --template-file infrastructure/vpc-setup.yaml \
        --stack-name "$stack_name" \
        --parameter-overrides Environment="$ENVIRONMENT" \
        --capabilities CAPABILITY_IAM \
        --region "$AWS_REGION" \
        --no-fail-on-empty-changeset
    
    log_success "VPC infrastructure deployed"
}

# Deploy monitoring infrastructure
deploy_monitoring() {
    log_info "Deploying monitoring infrastructure..."
    
    local stack_name="${ENVIRONMENT}-a2a-agents-monitoring"
    
    aws cloudformation deploy \
        --template-file infrastructure/monitoring.yaml \
        --stack-name "$stack_name" \
        --parameter-overrides \
            Environment="$ENVIRONMENT" \
            AlarmEmail="${ALARM_EMAIL:-devops@company.com}" \
        --capabilities CAPABILITY_IAM \
        --region "$AWS_REGION" \
        --no-fail-on-empty-changeset
    
    log_success "Monitoring infrastructure deployed"
}

# Get VPC connector ARN
get_vpc_connector_arn() {
    local stack_name="${ENVIRONMENT}-a2a-agents-vpc"
    aws cloudformation describe-stacks \
        --stack-name "$stack_name" \
        --region "$AWS_REGION" \
        --query 'Stacks[0].Outputs[?OutputKey==`VPCConnectorArn`].OutputValue' \
        --output text
}

# Deploy App Runner service
deploy_app_runner_service() {
    local service_name=$1
    local agent_name=$2
    local port=$3
    local is_public=$4
    local vpc_connector_arn=$5
    
    log_info "Deploying App Runner service: $service_name"
    
    # Get OPENAI_API_KEY from Secrets Manager if not in environment
    local openai_key_arn=""
    if [ -z "$OPENAI_API_KEY" ]; then
        openai_key_arn="arn:aws:secretsmanager:${AWS_REGION}:${AWS_ACCOUNT_ID}:secret:${ENVIRONMENT}-openai-api-key"
    fi
    
    # Determine egress type
    local egress_type="VPC"
    if [ "$is_public" = "true" ]; then
        egress_type="DEFAULT"
    fi

    # Check if service already exists
    if aws apprunner describe-service --service-arn "arn:aws:apprunner:${AWS_REGION}:${AWS_ACCOUNT_ID}:service/${service_name}/*" &> /dev/null; then
        log_warning "Service $service_name already exists. Updating..."
        local service_arn=$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" --output text)
        
        # Update existing service
        aws apprunner update-service \
            --service-arn "$service_arn" \
            --source-configuration "{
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
                \"AuthenticationConfiguration\": {
                    \"AccessRoleArn\": \"arn:aws:iam::${AWS_ACCOUNT_ID}:role/service-role/AppRunnerECRAccessRole\"
                },
                \"AutoDeploymentsEnabled\": true
            }" \
            --network-configuration "{
                \"EgressConfiguration\": {
                    \"EgressType\": \"${egress_type}\",
                    \"VpcConnectorArn\": \"${vpc_connector_arn}\"
                }
            }" \
            --health-check-configuration '{
                "Protocol": "HTTP",
                "Path": "/.well-known/agent.json",
                "Interval": 10,
                "Timeout": 5,
                "HealthyThreshold": 2,
                "UnhealthyThreshold": 5
            }' \
            --region "$AWS_REGION" > "/tmp/${service_name}-service.json"
    else
        # Create new service
        aws apprunner create-service \
            --service-name "$service_name" \
            --source-configuration "{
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
                \"AuthenticationConfiguration\": {
                    \"AccessRoleArn\": \"arn:aws:iam::${AWS_ACCOUNT_ID}:role/service-role/AppRunnerECRAccessRole\"
                },
                \"AutoDeploymentsEnabled\": true
            }" \
            --network-configuration "{
                \"EgressConfiguration\": {
                    \"EgressType\": \"${egress_type}\",
                    \"VpcConnectorArn\": \"${vpc_connector_arn}\"
                }
            }" \
            --instance-configuration '{
                "Cpu": "0.5 vCPU",
                "Memory": "1 GB"
            }' \
            --health-check-configuration '{
                "Protocol": "HTTP",
                "Path": "/.well-known/agent.json",
                "Interval": 10,
                "Timeout": 5,
                "HealthyThreshold": 2,
                "UnhealthyThreshold": 5
            }' \
            --region "$AWS_REGION" > "/tmp/${service_name}-service.json"
    fi
    
    log_success "App Runner service $service_name created"
}

# Wait for service to be ready
wait_for_service() {
    local service_name=$1
    local max_attempts=30
    local attempt=1
    
    log_info "Waiting for service $service_name to be ready..."
    
    while [ $attempt -le $max_attempts ]; do
        local status=$(aws apprunner describe-service \
            --service-arn "$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" --output text)" \
            --region "$AWS_REGION" \
            --query 'Service.Status' \
            --output text)
        
        if [ "$status" = "RUNNING" ]; then
            log_success "Service $service_name is running"
            return 0
        elif [ "$status" = "CREATE_FAILED" ] || [ "$status" = "DELETE_FAILED" ]; then
            log_error "Service $service_name failed to start"
            return 1
        fi
        
        log_info "Service $service_name status: $status (attempt $attempt/$max_attempts)"
        sleep 30
        ((attempt++))
    done
    
    log_error "Service $service_name did not start within expected time"
    return 1
}

# Get service URL
get_service_url() {
    local service_name=$1
    aws apprunner describe-service \
        --service-arn "$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" --output text)" \
        --region "$AWS_REGION" \
        --query 'Service.ServiceUrl' \
        --output text
}

# Main deployment function
main() {
    log_info "Starting A2A Agents deployment..."
    log_info "Environment: $ENVIRONMENT"
    log_info "AWS Region: $AWS_REGION"
    log_info "AWS Account: $AWS_ACCOUNT_ID"
    
    # Check prerequisites
    check_prerequisites
    
    # Create ECR repositories
    create_ecr_repositories
    
    # Login to ECR
    login_ecr
    
    # Deploy VPC infrastructure
    deploy_vpc
    
    # Deploy monitoring infrastructure
    deploy_monitoring
    
    # Get VPC connector ARN
    local vpc_connector_arn=$(get_vpc_connector_arn)
    log_info "VPC Connector ARN: $vpc_connector_arn"
    
    # Build and push images
    #build_and_push_image "trending-agent" "trending-agent"
    #build_and_push_image "analyzer-agent" "analyzer-agent"
    #build_and_push_image "host-agent" "host-agent"
    #build_and_push_image "client" "client"
    
    # Deploy private services first (VPC-only)
    deploy_app_runner_service "${ENVIRONMENT}-trending-agent" "trending-agent" "10020" "false" "$vpc_connector_arn"
    deploy_app_runner_service "${ENVIRONMENT}-analyzer-agent" "analyzer-agent" "10021" "false" "$vpc_connector_arn"
    deploy_app_runner_service "${ENVIRONMENT}-host-agent" "host-agent" "10022" "false" "$vpc_connector_arn"
    
    # Wait for private services to be ready
    wait_for_service "${ENVIRONMENT}-trending-agent"
    wait_for_service "${ENVIRONMENT}-analyzer-agent"
    wait_for_service "${ENVIRONMENT}-host-agent"
    
    # Get private service URLs
    local trending_url=$(get_service_url "${ENVIRONMENT}-trending-agent")
    local analyzer_url=$(get_service_url "${ENVIRONMENT}-analyzer-agent")
    local host_url=$(get_service_url "${ENVIRONMENT}-host-agent")
    
    log_info "Private service URLs:"
    log_info "  Trending Agent: $trending_url"
    log_info "  Analyzer Agent: $analyzer_url"
    log_info "  Host Agent: $host_url"
    
    # Deploy public client service (VPC and Internet)
    deploy_app_runner_service "${ENVIRONMENT}-client" "client" "8080" "true" "$vpc_connector_arn"
    
    # Wait for client service
    wait_for_service "${ENVIRONMENT}-client"
    
    local client_url=$(get_service_url "${ENVIRONMENT}-client")
    
    log_success "Deployment completed successfully!"
    log_info ""
    log_info "========================================"
    log_info "Service URLs:"
    log_info "========================================"
    log_info "  Client (Public): https://$client_url"
    log_info "  Trending Agent (Private): https://$trending_url"
    log_info "  Analyzer Agent (Private): https://$analyzer_url"
    log_info "  Host Agent (Private): https://$host_url"
    log_info "========================================"
    
    # Save URLs to file
    cat > deployment-urls.txt << EOF
# A2A Agents Deployment URLs
# Environment: $ENVIRONMENT
# AWS Account: $AWS_ACCOUNT_ID
# Region: $AWS_REGION
# Deployed: $(date)

# Public Endpoint
CLIENT_URL=https://$client_url

# Private Endpoints (VPC-only)
TRENDING_AGENT_URL=https://$trending_url
ANALYZER_AGENT_URL=https://$analyzer_url
HOST_AGENT_URL=https://$host_url

# Test the deployment
# curl https://$client_url/.well-known/agent.json
EOF
    
    log_success "URLs saved to deployment-urls.txt"
}

# Run main function
main "$@"
