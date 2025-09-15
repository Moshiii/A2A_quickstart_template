#!/bin/bash

# A2A Agents AWS App Runner Deployment Script
# Deploys mcp-server (public) and openai-agent, trending-agent, analyzer-agent (private) with VPC configuration

set -e

# Configuration
ENVIRONMENT=${ENVIRONMENT:-prod}
AWS_REGION=${AWS_REGION:-us-east-1}
EXPECTED_ACCOUNT_ID="738983679064"
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
ALARM_EMAIL="team@isek.xyz"
OPENAI_IMAGE_REPO="openai-agent"
OPENAI_SERVICE_NAME="openai-agent"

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
    
    local repositories=("mcp-server" "openai-agent" "trending-agent" "analyzer-agent")
    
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

# Generate secure API key
generate_api_key() {
    # Generate a 32-character random API key
    openssl rand -hex 16
}

# Deploy API Gateway
deploy_api_gateway() {
    local mcp_server_url=$1
    local api_key=$2
    
    log_info "Deploying API Gateway..."
    
    local stack_name="${ENVIRONMENT}-a2a-agents-api-gateway"
    
    aws cloudformation deploy \
        --template-file infrastructure/api-gateway.yaml \
        --stack-name "$stack_name" \
        --parameter-overrides \
            Environment="$ENVIRONMENT" \
            McpServerUrl="$mcp_server_url" \
            ApiGatewayApiKey="$api_key" \
        --capabilities CAPABILITY_IAM \
        --region "$AWS_REGION" \
        --no-fail-on-empty-changeset
    
    log_success "API Gateway deployed"
}

# Get API Gateway URL
get_api_gateway_url() {
    local stack_name="${ENVIRONMENT}-a2a-agents-api-gateway"
    aws cloudformation describe-stacks \
        --stack-name "$stack_name" \
        --region "$AWS_REGION" \
        --query 'Stacks[0].Outputs[?OutputKey==`ApiGatewayUrl`].OutputValue' \
        --output text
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

# Get VPC ID
get_vpc_id() {
    local stack_name="${ENVIRONMENT}-a2a-agents-vpc"
    aws cloudformation describe-stacks \
        --stack-name "$stack_name" \
        --region "$AWS_REGION" \
        --query 'Stacks[0].Outputs[?OutputKey==`VPCId`].OutputValue' \
        --output text
}

# Get App Runner Interface VPC Endpoint ID
get_apprunner_vpce_id() {
    local stack_name="${ENVIRONMENT}-a2a-agents-vpc"
    aws cloudformation describe-stacks \
        --stack-name "$stack_name" \
        --region "$AWS_REGION" \
        --query 'Stacks[0].Outputs[?OutputKey==`AppRunnerVpcEndpointId`].OutputValue' \
        --output text
}

# Validate VPC Ingress Connection ARN shape
is_valid_vpc_ingress_arn() {
    local arn=$1
    if [[ "$arn" == arn:aws:apprunner:*:*:vpcingressconnection/*/* ]]; then
        return 0
    fi
    return 1
}

# Resolve VPC Ingress Connection ARN by its well-known name (<service>-ingress)
resolve_vpc_ingress_arn_by_name() {
    local service_name=$1
    local conn_name="${service_name}-ingress"
    aws apprunner list-vpc-ingress-connections \
        --region "$AWS_REGION" \
        --query "VpcIngressConnectionSummaryList[?VpcIngressConnectionName=='$conn_name'].VpcIngressConnectionArn | [0]" \
        --output text
}

# Resolve VPC Ingress Connection ARN by associated ServiceArn
resolve_vpc_ingress_arn_by_service() {
    local service_name=$1
    local service_arn=$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" --output text)
    if [ -z "$service_arn" ] || [ "$service_arn" = "None" ]; then
        echo ""
        return 0
    fi
    aws apprunner list-vpc-ingress-connections \
        --region "$AWS_REGION" \
        --query "VpcIngressConnectionSummaryList[?ServiceArn=='$service_arn'].VpcIngressConnectionArn | [0]" \
        --output text
}

# Create or get VPC Ingress Connection for a service
create_or_get_vpc_ingress_connection() {
    local service_name=$1

    local service_arn=$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" --output text)
    if [ -z "$service_arn" ] || [ "$service_arn" = "None" ]; then
        log_error "Service $service_name not found when creating VPC ingress connection"
        return 1
    fi

    # Check for existing connection by name first
    local conn_name="${service_name}-ingress"
    local existing_arn=$(resolve_vpc_ingress_arn_by_name "$service_name")
    if [ -n "$existing_arn" ] && [ "$existing_arn" != "None" ]; then
        echo "$existing_arn"
        return 0
    fi

    local vpc_id=$(get_vpc_id)
    local vpce_id=$(get_apprunner_vpce_id)
    if [ -z "$vpc_id" ] || [ "$vpc_id" = "None" ]; then
        log_error "VPC ID not found; ensure VPC stack outputs VPCId"
        return 1
    fi
    if [ -z "$vpce_id" ] || [ "$vpce_id" = "None" ]; then
        log_error "App Runner interface VPC endpoint ID not found; ensure VPC stack created it"
        return 1
    fi

    log_info "Creating VPC ingress connection for $service_name"
    # Create connection and capture ARN directly
    local conn_arn
    set +e
    conn_arn=$(aws apprunner create-vpc-ingress-connection \
        --service-arn "$service_arn" \
        --vpc-ingress-connection-name "$conn_name" \
        --ingress-vpc-configuration "{\"VpcId\":\"$vpc_id\",\"VpcEndpointId\":\"$vpce_id\"}" \
        --region "$AWS_REGION" \
        --query 'VpcIngressConnection.VpcIngressConnectionArn' \
        --output text 2>/tmp/apprunner_ingress_err.txt)
    local create_rc=$?
    set -e
    if [ $create_rc -ne 0 ]; then
        # If limit reached (or already exists) fallback to resolve by service ARN
        conn_arn=$(resolve_vpc_ingress_arn_by_service "$service_name")
    fi
    if [ -z "$conn_arn" ]; then
        # Fallback to listing in case of parsing issues
        conn_arn=$(aws apprunner list-vpc-ingress-connections --region "$AWS_REGION" --query "VpcIngressConnectionSummaryList[?ServiceArn=='$service_arn'].VpcIngressConnectionArn | [0]" --output text)
    fi
    if [ -z "$conn_arn" ] || [ "$conn_arn" = "None" ]; then
        log_error "Failed to obtain VPC Ingress Connection ARN for $service_name"
        return 1
    fi
    echo "$conn_arn"
}

# Wait for VPC Ingress Connection to be AVAILABLE
wait_for_ingress_connection() {
    local conn_arn=$1
    local service_name=$2
    if [ -z "$conn_arn" ] || [ "$conn_arn" = "None" ] || ! is_valid_vpc_ingress_arn "$conn_arn"; then
        log_warning "Invalid or unknown VPC Ingress Connection ARN. Attempting to resolve by name..."
        if [ -n "$service_name" ]; then
            conn_arn=$(resolve_vpc_ingress_arn_by_name "$service_name")
        fi
        if [ -z "$conn_arn" ] || [ "$conn_arn" = "None" ] || ! is_valid_vpc_ingress_arn "$conn_arn"; then
            log_warning "Could not resolve by name. Attempting to resolve by service..."
            if [ -n "$service_name" ]; then
                conn_arn=$(resolve_vpc_ingress_arn_by_service "$service_name")
            fi
            if [ -z "$conn_arn" ] || [ "$conn_arn" = "None" ] || ! is_valid_vpc_ingress_arn "$conn_arn"; then
                log_error "Unable to resolve a valid VPC Ingress Connection ARN"
                return 1
            fi
        fi
    fi
    local max_attempts=30
    local attempt=1
    while [ $attempt -le $max_attempts ]; do
        local status=$(aws apprunner describe-vpc-ingress-connection \
            --vpc-ingress-connection-arn "$conn_arn" \
            --region "$AWS_REGION" \
            --query 'VpcIngressConnection.Status' \
            --output text)

        if [ "$status" = "AVAILABLE" ]; then
            log_success "VPC Ingress Connection is AVAILABLE"
            return 0
        elif [ "$status" = "FAILED" ] || [ "$status" = "DELETED" ] || [ "$status" = "DELETING" ]; then
            log_error "VPC Ingress Connection failed with status: $status"
            return 1
        fi

        log_info "Ingress connection status: $status (attempt $attempt/$max_attempts)"
        sleep 10
        ((attempt++))
    done
    log_error "VPC Ingress Connection did not become AVAILABLE in time"
    return 1
}

# Get private hostname for a service via its VPC Ingress Connection if present; fallback to service URL
get_private_service_hostname() {
    local service_name=$1
    local service_arn=$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" --output text)
    if [ -z "$service_arn" ] || [ "$service_arn" = "None" ]; then
        echo ""
        return 0
    fi
    local conn_arn=$(resolve_vpc_ingress_arn_by_name "$service_name")
    if [ -z "$conn_arn" ] || [ "$conn_arn" = "None" ]; then
        conn_arn=$(resolve_vpc_ingress_arn_by_service "$service_name")
    fi
    if [ -n "$conn_arn" ] && [ "$conn_arn" != "None" ]; then
        local domain=$(aws apprunner describe-vpc-ingress-connection --vpc-ingress-connection-arn "$conn_arn" --region "$AWS_REGION" --query 'VpcIngressConnection.DomainName' --output text)
        if [ -n "$domain" ] && [ "$domain" != "None" ]; then
            echo "$domain"
            return 0
        fi
    fi
    # Fallback to service URL
    local fallback=$(get_service_url "$service_name")
    echo "$fallback"
}

# Update an agent service to set AGENT_BASE_URL (keeps private ingress + VPC egress)
update_agent_base_url() {
    local service_name=$1
    local agent_name=$2
    local port=$3
    local vpc_connector_arn=$4
    local agent_base_url=$5

    # Check if service is already in operation (skip update to avoid conflicts)
    if is_service_in_operation "$service_name"; then
        log_warning "Service $service_name is in OPERATION_IN_PROGRESS state. Skipping AGENT_BASE_URL update."
        return 0
    fi

    local existing_arn=$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" --output text)
    if [ -z "$existing_arn" ] || [ "$existing_arn" = "None" ]; then
        log_error "Service $service_name not found for AGENT_BASE_URL update"
        return 1
    fi

    local network_config='{"IngressConfiguration":{"IsPubliclyAccessible": false}, "EgressConfiguration":{"EgressType": "VPC", "VpcConnectorArn": "'"${vpc_connector_arn}"'"}}'

    # Build baseline runtime env
    local runtime_env="\"PORT\": \"${port}\", \"ENVIRONMENT\": \"${ENVIRONMENT}\", \"AWS_REGION\": \"${AWS_REGION}\", \"AGENT_BASE_URL\": \"${agent_base_url}\""

    # OPENAI_API_KEY support (runtime secret if not set)
    local secrets_fragment=""
    if [ -z "$OPENAI_API_KEY" ]; then
        local openai_key_arn="arn:aws:secretsmanager:${AWS_REGION}:${AWS_ACCOUNT_ID}:secret:${ENVIRONMENT}-openai-api-key"
        secrets_fragment=", \"RuntimeEnvironmentSecrets\": [{ \"Name\": \"OPENAI_API_KEY\", \"Value\": \"${openai_key_arn}\" }]"
    else
        runtime_env="${runtime_env}, \"OPENAI_API_KEY\": \"${OPENAI_API_KEY}\""
    fi

    log_info "Updating $service_name AGENT_BASE_URL to $agent_base_url"
    aws apprunner update-service \
        --service-arn "$existing_arn" \
        --source-configuration "{
            \"ImageRepository\": {
                \"ImageIdentifier\": \"${ECR_REGISTRY}/${agent_name}:latest\",
                \"ImageConfiguration\": {
                    \"Port\": \"${port}\",
                    \"RuntimeEnvironmentVariables\": { ${runtime_env} }${secrets_fragment}
                },
                \"ImageRepositoryType\": \"ECR\"
            },
            \"AuthenticationConfiguration\": {
                \"AccessRoleArn\": \"arn:aws:iam::${AWS_ACCOUNT_ID}:role/service-role/AppRunnerECRAccessRole\"
            },
            \"AutoDeploymentsEnabled\": true
        }" \
        --network-configuration "$network_config" \
        --region "$AWS_REGION" > "/tmp/${service_name}-update.json"
}

# Check if service is in operation
is_service_in_operation() {
    local service_name=$1
    local service_arn=$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" --output text)
    if [ -z "$service_arn" ] || [ "$service_arn" = "None" ]; then
        return 1  # Service doesn't exist
    fi
    
    local status=$(aws apprunner describe-service \
        --service-arn "$service_arn" \
        --region "$AWS_REGION" \
        --query 'Service.Status' \
        --output text)
    
    if [ "$status" = "OPERATION_IN_PROGRESS" ]; then
        return 0  # Service is in operation
    fi
    return 1  # Service is not in operation
}

# Deploy App Runner service
deploy_app_runner_service() {
    local service_name=$1
    local agent_name=$2
    local port=$3
    local is_public=$4
    local vpc_connector_arn=$5
    
    log_info "Deploying App Runner service: $service_name"
    
    # Check if service is already in operation (skip update to avoid conflicts)
    if is_service_in_operation "$service_name"; then
        log_warning "Service $service_name is in OPERATION_IN_PROGRESS state. Skipping update to avoid conflicts."
        log_info "Auto-deployment will handle the image update automatically."
        return 0
    fi
    
    # Get OPENAI_API_KEY from Secrets Manager if not in environment
    local openai_key_arn=""
    if [ -z "$OPENAI_API_KEY" ]; then
        openai_key_arn="arn:aws:secretsmanager:${AWS_REGION}:${AWS_ACCOUNT_ID}:secret:${ENVIRONMENT}-openai-api-key"
    fi
    
    # Determine ingress/egress
    local ingress_public=$is_public
    local egress_type="VPC"

    # Determine health check path per service
    local health_path="/.well-known/agent-card.json"
    if [ "$agent_name" = "mcp-server" ]; then
        health_path="/v1/health"
    fi

    # Build network configuration JSON (ingress + egress)
    local network_config="{\"IngressConfiguration\":{\"IsPubliclyAccessible\": ${ingress_public}}, \"EgressConfiguration\":{\"EgressType\": \"${egress_type}\""
    if [ "$egress_type" = "VPC" ]; then
        network_config+=" ,\"VpcConnectorArn\": \"${vpc_connector_arn}\""
    fi
    network_config+="}}"

    # Build runtime environment variables JSON
    local runtime_env="\"PORT\": \"${port}\", \"OPENAI_API_KEY\": \"${OPENAI_API_KEY:-from-secrets}\", \"ENVIRONMENT\": \"${ENVIRONMENT}\", \"AWS_REGION\": \"${AWS_REGION}\""
    if [ "$agent_name" = "mcp-server" ] && [ -n "$MCP_AGENT_URLS" ]; then
        runtime_env+=", \"AGENT_URLS\": \"${MCP_AGENT_URLS}\""
    fi
    if [ "$agent_name" = "mcp-server" ] && [ -n "$API_GATEWAY_API_KEY" ]; then
        runtime_env+=", \"API_GATEWAY_API_KEY\": \"${API_GATEWAY_API_KEY}\""
    fi

    # Build runtime secrets fragment if OPENAI key is sourced from Secrets Manager
    local secrets_fragment=""
    if [ -z "$OPENAI_API_KEY" ] && [ -n "$openai_key_arn" ]; then
        secrets_fragment=", \"RuntimeEnvironmentSecrets\": [{ \"Name\": \"OPENAI_API_KEY\", \"Value\": \"${openai_key_arn}\" }]"
    fi

    # Check if service already exists (update network config to ensure VPC egress; otherwise create)
    local existing_arn=$(aws apprunner list-services --region "$AWS_REGION" --query "ServiceSummaryList[?ServiceName=='$service_name'].ServiceArn" --output text)
    if [ -n "$existing_arn" ] && [ "$existing_arn" != "None" ]; then
        log_warning "Service $service_name already exists. Ensuring configuration..."
        aws apprunner update-service \
            --service-arn "$existing_arn" \
            --source-configuration "{
                \"ImageRepository\": {
                    \"ImageIdentifier\": \"${ECR_REGISTRY}/${agent_name}:latest\",
                    \"ImageConfiguration\": {
                        \"Port\": \"${port}\",
                        \"RuntimeEnvironmentVariables\": { ${runtime_env} }${secrets_fragment}
                    },
                    \"ImageRepositoryType\": \"ECR\"
                },
                \"AuthenticationConfiguration\": {
                    \"AccessRoleArn\": \"arn:aws:iam::${AWS_ACCOUNT_ID}:role/service-role/AppRunnerECRAccessRole\"
                },
                \"AutoDeploymentsEnabled\": true
            }" \
            --network-configuration "$network_config" \
            --region "$AWS_REGION" > "/tmp/${service_name}-service.json"
        log_success "App Runner service $service_name updated"
        return 0
    fi

    # Create new service
        aws apprunner create-service \
            --service-name "$service_name" \
            --source-configuration "{
                \"ImageRepository\": {
                    \"ImageIdentifier\": \"${ECR_REGISTRY}/${agent_name}:latest\",
                    \"ImageConfiguration\": {
                        \"Port\": \"${port}\",
                        \"RuntimeEnvironmentVariables\": { ${runtime_env} }${secrets_fragment}
                    },
                    \"ImageRepositoryType\": \"ECR\"
                },
                \"AuthenticationConfiguration\": {
                    \"AccessRoleArn\": \"arn:aws:iam::${AWS_ACCOUNT_ID}:role/service-role/AppRunnerECRAccessRole\"
                },
                \"AutoDeploymentsEnabled\": true
            }" \
            --network-configuration "$network_config" \
            --instance-configuration '{
                "Cpu": "0.5 vCPU",
                "Memory": "1 GB"
            }' \
            --health-check-configuration "{
                \"Protocol\": \"HTTP\",
                \"Path\": \"${health_path}\",
                \"Interval\": 10,
                \"Timeout\": 5,
                \"HealthyThreshold\": 2,
                \"UnhealthyThreshold\": 5
            }" \
            --region "$AWS_REGION" > "/tmp/${service_name}-service.json"
    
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
    build_and_push_image "openai-agent" "openai-agent"
    build_and_push_image "trending-agent" "trending-agent"
    build_and_push_image "analyzer-agent" "analyzer-agent"
    build_and_push_image "mcp-server" "mcp-server"
    
    # Deploy private services first (VPC-only)
    deploy_app_runner_service "${ENVIRONMENT}-openai-agent" "openai-agent" "9999" "false" "$vpc_connector_arn"
    deploy_app_runner_service "${ENVIRONMENT}-trending-agent" "trending-agent" "10020" "false" "$vpc_connector_arn"
    deploy_app_runner_service "${ENVIRONMENT}-analyzer-agent" "analyzer-agent" "10021" "false" "$vpc_connector_arn"
    
    # Wait for private services to be ready
    wait_for_service "${ENVIRONMENT}-openai-agent"
    wait_for_service "${ENVIRONMENT}-trending-agent"
    wait_for_service "${ENVIRONMENT}-analyzer-agent"
    
    # Get initial service URLs (may be None until ingress connections are active)
    local trending_url=$(get_service_url "${ENVIRONMENT}-trending-agent" || true)
    local analyzer_url=$(get_service_url "${ENVIRONMENT}-analyzer-agent" || true)
    local openai_url=$(get_service_url "${ENVIRONMENT}-openai-agent" || true)
    
    log_info "Private service URLs:"
    if [ -z "$trending_url" ] || [ "$trending_url" = "None" ]; then trending_url="(pending)"; fi
    if [ -z "$analyzer_url" ] || [ "$analyzer_url" = "None" ]; then analyzer_url="(pending)"; fi
    if [ -z "$openai_url" ] || [ "$openai_url" = "None" ]; then openai_url="(pending)"; fi
    log_info "  Trending Agent: $trending_url"
    log_info "  Analyzer Agent: $analyzer_url"
    log_info "  OpenAI Agent: $openai_url"
    
    # Create VPC ingress connections for private agents so they get private DNS endpoints
    local trend_conn=$(create_or_get_vpc_ingress_connection "${ENVIRONMENT}-trending-agent")
    local analy_conn=$(create_or_get_vpc_ingress_connection "${ENVIRONMENT}-analyzer-agent")
    local openai_conn=$(create_or_get_vpc_ingress_connection "${ENVIRONMENT}-openai-agent")

    wait_for_ingress_connection "$trend_conn" "${ENVIRONMENT}-trending-agent"
    wait_for_ingress_connection "$analy_conn" "${ENVIRONMENT}-analyzer-agent"
    wait_for_ingress_connection "$openai_conn" "${ENVIRONMENT}-openai-agent"

    # Fetch private domains from the services (same describe output, ServiceUrl resolves privately inside VPC)
    trending_url=$(get_private_service_hostname "${ENVIRONMENT}-trending-agent")
    analyzer_url=$(get_private_service_hostname "${ENVIRONMENT}-analyzer-agent")
    openai_url=$(get_private_service_hostname "${ENVIRONMENT}-openai-agent")

    if [ -z "$trending_url" ] || [ "$trending_url" = "None" ]; then
        log_error "Failed to resolve private DNS for Trending Agent"; exit 1
    fi
    if [ -z "$analyzer_url" ] || [ "$analyzer_url" = "None" ]; then
        log_error "Failed to resolve private DNS for Analyzer Agent"; exit 1
    fi
    if [ -z "$openai_url" ] || [ "$openai_url" = "None" ]; then
        log_error "Failed to resolve private DNS for OpenAI Agent"; exit 1
    fi

    # Normalize to full https URLs
    case "$openai_url" in
        https://*) :;;
        *) openai_url="https://${openai_url}";;
    esac
    case "$trending_url" in
        https://*) :;;
        *) trending_url="https://${trending_url}";;
    esac
    case "$analyzer_url" in
        https://*) :;;
        *) analyzer_url="https://${analyzer_url}";;
    esac

    # Set MCP agent URLs env var (comma-separated)
    export MCP_AGENT_URLS="${openai_url},${trending_url},${analyzer_url}"

    # Update AGENT_BASE_URL on each agent so their cards self-report correctly
    update_agent_base_url "${ENVIRONMENT}-openai-agent" "openai-agent" "9999" "$vpc_connector_arn" "$openai_url"
    update_agent_base_url "${ENVIRONMENT}-trending-agent" "trending-agent" "10020" "$vpc_connector_arn" "$trending_url"
    update_agent_base_url "${ENVIRONMENT}-analyzer-agent" "analyzer-agent" "10021" "$vpc_connector_arn" "$analyzer_url"

    # Deploy public MCP server (REST API) with private agent URLs (no auth initially)
    deploy_app_runner_service "${ENVIRONMENT}-mcp-server" "mcp-server" "8080" "true" "$vpc_connector_arn"
    
    # Wait for MCP server to be ready
    wait_for_service "${ENVIRONMENT}-mcp-server"
    
    local mcp_url=$(get_service_url "${ENVIRONMENT}-mcp-server")
    log_info "MCP Server deployed at: https://$mcp_url"
    
    # Generate API key for API Gateway authentication
    local api_key=$(generate_api_key)
    log_info "Generated API Gateway API key"
    
    # Deploy API Gateway pointing to MCP server
    deploy_api_gateway "$mcp_url" "$api_key"
    
    local api_gateway_url=$(get_api_gateway_url)
    log_info "API Gateway deployed at: $api_gateway_url"
    
    # Now update MCP server with API key to enable authentication
    log_info "Updating MCP server with API key authentication..."
    export API_GATEWAY_API_KEY="$api_key"
    deploy_app_runner_service "${ENVIRONMENT}-mcp-server" "mcp-server" "8080" "true" "$vpc_connector_arn"
    
    # Wait for MCP server update to complete
    wait_for_service "${ENVIRONMENT}-mcp-server"
    
    log_success "Deployment completed successfully!"
    log_info ""
    log_info "========================================"
    log_info "Service URLs:"
    log_info "========================================"
    log_info "  API Gateway (Public): $api_gateway_url"
    log_info "  MCP Server (Direct): https://$mcp_url"
    log_info "  Trending Agent (Private): $trending_url"
    log_info "  Analyzer Agent (Private): $analyzer_url"
    log_info "  OpenAI Agent (Private): $openai_url"
    log_info "========================================"
    log_info "API Gateway API Key: $api_key"
    log_info "========================================"
    
    # Save URLs to file
    cat > deployment-urls.txt << EOF
# A2A Agents Deployment URLs
# Environment: $ENVIRONMENT
# AWS Account: $AWS_ACCOUNT_ID
# Region: $AWS_REGION
# Deployed: $(date)

# Public Endpoints
API_GATEWAY_URL=$api_gateway_url
MCP_SERVER_URL=https://$mcp_url

# Private Endpoints (VPC-only)
TRENDING_AGENT_URL=$trending_url
ANALYZER_AGENT_URL=$analyzer_url
OPENAI_AGENT_URL=$openai_url

# Authentication
API_GATEWAY_API_KEY=$api_key

# Test the deployment
# Health check (no auth required)
# curl $api_gateway_url/health

# Test with authentication
# curl -H "Authorization: Bearer $api_key" $api_gateway_url/agents
EOF
    
    log_success "URLs saved to deployment-urls.txt"
}

# Run main function
main "$@"
