#!/bin/bash

# Build script for A2A agents on AWS CodeBuild
# Usage: ./build-agents.sh [--create-projects] [--build-all] [--agent <agent-name>]

set -e

# Configuration
ENVIRONMENT=${ENVIRONMENT:-prod}
REGION=${AWS_DEFAULT_REGION:-"us-east-1"}
EXPECTED_ACCOUNT_ID="738983679064"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
SOURCE_LOCATION=${SOURCE_LOCATION:-"."}
SERVICE_ROLE_ARN=${CODEBUILD_SERVICE_ROLE:-"arn:aws:iam::${ACCOUNT_ID}:role/service-role/codebuild-service-role"}

# Agent configurations
# Order matters; ports must align with names by index
AGENT_NAMES=("mcp-server" "openai-agent" "trending-agent" "analyzer-agent")
AGENT_PORTS=("8080" "9999" "10020" "10021")

# Function to get agent port
get_agent_port() {
    local agent_name=$1
    for i in "${!AGENT_NAMES[@]}"; do
        if [ "${AGENT_NAMES[$i]}" = "$agent_name" ]; then
            echo "${AGENT_PORTS[$i]}"
            return
        fi
    done
    echo ""
}

# Function to check if agent exists
agent_exists() {
    local agent_name=$1
    for agent in "${AGENT_NAMES[@]}"; do
        if [ "$agent" = "$agent_name" ]; then
            return 0
        fi
    done
    return 1
}

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1"
    exit 1
}

check_prerequisites() {
    log "Checking prerequisites..."
    
    # Check AWS CLI
    if ! command -v aws &> /dev/null; then
        error "AWS CLI is not installed"
    fi
    
    # Check AWS credentials
    if ! aws sts get-caller-identity &> /dev/null; then
        error "AWS credentials not configured"
    fi
    
    # Validate AWS account
    if [ "$ACCOUNT_ID" != "$EXPECTED_ACCOUNT_ID" ]; then
        error "Wrong AWS account. Expected: $EXPECTED_ACCOUNT_ID, Got: $ACCOUNT_ID"
    fi
    
    # Check if ECR repositories exist
    for agent in "${AGENT_NAMES[@]}"; do
        if ! aws ecr describe-repositories --repository-names "$agent" --region "$REGION" &> /dev/null; then
            warn "ECR repository '$agent' does not exist. Creating..."
            aws ecr create-repository \
                --repository-name "$agent" \
                --region "$REGION" \
                --image-scanning-configuration scanOnPush=true
        fi
    done
    
    log "Prerequisites check completed"
}

create_build_project() {
    local agent=$1
    local port=$(get_agent_port "$agent")
    
    log "Creating CodeBuild project for $agent..."
    
    cat > "/tmp/${agent}-project.json" << EOF
{
    "name": "${agent}-build",
    "description": "Build project for ${agent}",
    "source": {
        "type": "GITHUB",
        "location": "${SOURCE_LOCATION}",
        "buildspec": "${agent}/buildspec.yml"
    },
    "artifacts": {
        "type": "NO_ARTIFACTS"
    },
    "environment": {
        "type": "LINUX_CONTAINER",
        "image": "aws/codebuild/amazonlinux2-x86_64-standard:3.0",
        "computeType": "BUILD_GENERAL1_MEDIUM",
        "privilegedMode": true,
        "environmentVariables": [
            {
                "name": "AWS_DEFAULT_REGION",
                "value": "${REGION}"
            },
            {
                "name": "AWS_ACCOUNT_ID",
                "value": "${ACCOUNT_ID}"
            },
            {
                "name": "IMAGE_REPO_NAME",
                "value": "${agent}"
            },
            {
                "name": "IMAGE_TAG",
                "value": "latest"
            }
        ]
    },
    "serviceRole": "${SERVICE_ROLE_ARN}",
    "timeoutInMinutes": 60
}
EOF

    # Check if project exists by trying to get it
    if aws codebuild batch-get-projects --names "${agent}-build" --region "$REGION" --query 'projects[0].name' --output text 2>/dev/null | grep -q "${agent}-build"; then
        warn "Project ${agent}-build already exists, updating..."
        if ! aws codebuild update-project --cli-input-json "file:///tmp/${agent}-project.json" --region "$REGION" &> /dev/null; then
            warn "Update failed, creating new project..."
            aws codebuild create-project --cli-input-json "file:///tmp/${agent}-project.json" --region "$REGION"
        fi
    else
        log "Creating new CodeBuild project: ${agent}-build"
        aws codebuild create-project --cli-input-json "file:///tmp/${agent}-project.json" --region "$REGION"
    fi
    
    rm "/tmp/${agent}-project.json"
    log "Created/updated CodeBuild project: ${agent}-build"
}

start_build() {
    local agent=$1
    
    log "Starting build for $agent..."
    
    local build_id=$(aws codebuild start-build \
        --project-name "${agent}-build" \
        --region "$REGION" \
        --query 'build.id' \
        --output text)
    
    if [ $? -eq 0 ]; then
        log "Build started for $agent with ID: $build_id"
        echo "$build_id"
    else
        error "Failed to start build for $agent"
    fi
}

wait_for_build() {
    local build_id=$1
    local agent=$2
    
    log "Waiting for build $build_id to complete..."
    
    while true; do
        local status=$(aws codebuild batch-get-builds \
            --ids "$build_id" \
            --region "$REGION" \
            --query 'builds[0].buildStatus' \
            --output text)
        
        case $status in
            "SUCCEEDED")
                log "Build $build_id for $agent completed successfully"
                return 0
                ;;
            "FAILED"|"FAULT"|"STOPPED"|"TIMED_OUT")
                error "Build $build_id for $agent failed with status: $status"
                ;;
            "IN_PROGRESS")
                echo -n "."
                sleep 10
                ;;
            *)
                warn "Unknown build status: $status"
                sleep 10
                ;;
        esac
    done
}

show_usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  --create-projects    Create CodeBuild projects for all agents"
    echo "  --build-all         Build all agents"
    echo "  --agent <name>      Build specific service (mcp-server, openai-agent, trending-agent, analyzer-agent)"
    echo "  --wait              Wait for builds to complete"
    echo "  --help              Show this help message"
    echo ""
    echo "Environment variables:"
    echo "  AWS_DEFAULT_REGION      AWS region (default: us-east-1)"
    echo "  SOURCE_LOCATION         Source location for CodeBuild (default: .)"
    echo "  CODEBUILD_SERVICE_ROLE  CodeBuild service role ARN"
}

main() {
    local create_projects=false
    local build_all=false
    local specific_agent=""
    local wait_for_completion=false
    local build_ids=()
    
    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            --create-projects)
                create_projects=true
                shift
                ;;
            --build-all)
                build_all=true
                shift
                ;;
            --agent)
                specific_agent="$2"
                shift 2
                ;;
            --wait)
                wait_for_completion=true
                shift
                ;;
            --help)
                show_usage
                exit 0
                ;;
            *)
                error "Unknown option: $1"
                ;;
        esac
    done
    
    # Validate specific agent
    if [ -n "$specific_agent" ] && ! agent_exists "$specific_agent"; then
        error "Invalid agent name: $specific_agent. Valid agents: ${AGENT_NAMES[*]}"
    fi
    
    check_prerequisites
    
    if [ "$create_projects" = true ]; then
        log "Creating CodeBuild projects..."
        for agent in "${AGENT_NAMES[@]}"; do
            create_build_project "$agent"
        done
        log "All CodeBuild projects created/updated"
    fi
    
    if [ "$build_all" = true ]; then
        log "Building all agents..."
        for agent in "${AGENT_NAMES[@]}"; do
            build_id=$(start_build "$agent")
            build_ids+=("$build_id:$agent")
        done
    elif [ -n "$specific_agent" ]; then
        log "Building specific agent: $specific_agent"
        build_id=$(start_build "$specific_agent")
        build_ids+=("$build_id:$specific_agent")
    fi
    
    if [ "$wait_for_completion" = true ] && [ ${#build_ids[@]} -gt 0 ]; then
        log "Waiting for all builds to complete..."
        for build_info in "${build_ids[@]}"; do
            IFS=':' read -r build_id agent <<< "$build_info"
            wait_for_build "$build_id" "$agent"
        done
        log "All builds completed"
    fi
    
    if [ ${#build_ids[@]} -gt 0 ]; then
        log "Build IDs:"
        for build_info in "${build_ids[@]}"; do
            IFS=':' read -r build_id agent <<< "$build_info"
            echo "  $agent: $build_id"
        done
    fi
}

# Run main function
main "$@"