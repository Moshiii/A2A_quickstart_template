#!/bin/bash

# A2A Agents IAM Roles Deployment Script
# This script deploys IAM roles and policies required for A2A agents

set -e

# Source common library
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"

# Display header
display_header "IAM Roles Deployment" "2.0"

# Main deployment function
deploy_iam_roles() {
    log_info "Deploying IAM roles and policies..."
    
    local stack_name="${ENVIRONMENT}-a2a-agents-iam"
    
    # Deploy IAM roles stack
    safe_aws_command "Deploying IAM roles CloudFormation stack" \
        aws cloudformation deploy \
            --template-file "${PROJECT_ROOT}/infrastructure/iam-roles.yaml" \
            --stack-name "$stack_name" \
            --parameter-overrides Environment="$ENVIRONMENT" \
            --capabilities CAPABILITY_NAMED_IAM \
            --region "$AWS_REGION" \
            --no-fail-on-empty-changeset
    
    log_success "IAM roles deployed successfully"
    
    # Get and display role ARNs
    echo ""
    log_info "Created IAM roles:"
    echo "========================================"
    
    local deployment_role_arn
    deployment_role_arn=$(get_stack_output "$stack_name" "DeploymentRoleArn")
    echo "Deployment Role ARN: $deployment_role_arn"
    
    local apprunner_service_role_arn
    apprunner_service_role_arn=$(get_stack_output "$stack_name" "AppRunnerServiceRoleArn")
    echo "App Runner Service Role ARN: $apprunner_service_role_arn"
    
    local apprunner_instance_role_arn
    apprunner_instance_role_arn=$(get_stack_output "$stack_name" "AppRunnerInstanceRoleArn")
    echo "App Runner Instance Role ARN: $apprunner_instance_role_arn"
    
    local ecr_access_role_arn
    ecr_access_role_arn=$(get_stack_output "$stack_name" "ECRAccessRoleArn")
    echo "ECR Access Role ARN: $ecr_access_role_arn"
    
    local deployment_user_name
    deployment_user_name=$(get_stack_output "$stack_name" "DeploymentUserName")
    echo "Deployment User Name: $deployment_user_name"
    
    echo "========================================"
    echo ""
    
    # Save role ARNs to file
    cat > "${PROJECT_ROOT}/iam-roles.txt" << EOF
# A2A Agents IAM Roles
# Environment: $ENVIRONMENT
# Created: $(date)

DEPLOYMENT_ROLE_ARN=$deployment_role_arn
APPRUNNER_SERVICE_ROLE_ARN=$apprunner_service_role_arn
APPRUNNER_INSTANCE_ROLE_ARN=$apprunner_instance_role_arn
ECR_ACCESS_ROLE_ARN=$ecr_access_role_arn
DEPLOYMENT_USER_NAME=$deployment_user_name

# Usage Instructions:
# 1. To use the deployment role from CLI:
#    aws sts assume-role --role-arn $deployment_role_arn --role-session-name A2ADeployment
#
# 2. For CI/CD, create access keys for user: $deployment_user_name
#    aws iam create-access-key --user-name $deployment_user_name
#
# 3. These roles are automatically used by the deployment scripts
EOF
    
    log_success "Role ARNs saved to iam-roles.txt"
}

# Create OpenAI API key secret
create_openai_secret() {
    if [ -z "$OPENAI_API_KEY" ]; then
        log_warning "OPENAI_API_KEY not set. Skipping secret creation."
        log_info "You can create it later with:"
        log_info "  aws secretsmanager create-secret --name '${ENVIRONMENT}-openai-api-key' --secret-string 'your-api-key'"
        return 0
    fi
    
    local secret_name="${ENVIRONMENT}-openai-api-key"
    
    log_info "Creating OpenAI API key secret..."
    
    # Check if secret already exists
    if aws secretsmanager describe-secret --secret-id "$secret_name" --region "$AWS_REGION" &> /dev/null; then
        log_info "Secret $secret_name already exists. Updating..."
        aws secretsmanager update-secret \
            --secret-id "$secret_name" \
            --secret-string "$OPENAI_API_KEY" \
            --region "$AWS_REGION" > /dev/null
    else
        log_info "Creating new secret: $secret_name"
        aws secretsmanager create-secret \
            --name "$secret_name" \
            --description "OpenAI API key for A2A agents in $ENVIRONMENT environment" \
            --secret-string "$OPENAI_API_KEY" \
            --region "$AWS_REGION" > /dev/null
    fi
    
    log_success "OpenAI API key secret created/updated"
}

# Main function
main() {
    # Check prerequisites
    check_prerequisites
    
    # Deploy IAM roles
    deploy_iam_roles
    
    # Create OpenAI secret
    create_openai_secret
    
    echo ""
    log_success "IAM setup completed successfully!"
    echo ""
    log_info "Next steps:"
    echo "1. Review the created roles in AWS IAM console"
    echo "2. Run './scripts/deploy.sh' to deploy the A2A agents"
    echo "3. Use the deployment user credentials for CI/CD pipelines"
    echo ""
    log_info "Security notes:"
    echo "- MFA is required for assuming the deployment role"
    echo "- Roles follow least-privilege principles"
    echo "- Secrets are encrypted with AWS KMS"
    echo ""
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -e|--environment)
            export ENVIRONMENT="$2"
            shift 2
            ;;
        -r|--region)
            export AWS_REGION="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  -e, --environment ENV    Environment (dev|staging|prod) [default: prod]"
            echo "  -r, --region REGION      AWS region [default: us-east-1]"
            echo "  -h, --help              Show this help message"
            echo ""
            echo "Environment variables:"
            echo "  OPENAI_API_KEY          OpenAI API key (optional - can be set later)"
            echo "  EXPECTED_ACCOUNT_ID     Expected AWS account ID [default: 738983679064]"
            exit 0
            ;;
        *)
            log_error "Unknown option: $1"
            exit 1
            ;;
    esac
done

# Run main function
main "$@"