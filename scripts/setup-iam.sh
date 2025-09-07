#!/bin/bash

# A2A Agents IAM Setup Script
# Creates IAM roles and users with required policies for deployment

# Source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

# Script configuration
readonly STACK_NAME="${ENVIRONMENT}-a2a-agents-iam"
readonly TEMPLATE_FILE="${PROJECT_ROOT}/infrastructure/iam-roles.yaml"

# Usage function
usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Creates IAM roles and users for A2A agents deployment"
    echo ""
    echo "Options:"
    echo "  -u, --create-user        Create IAM user in addition to role"
    echo "  -n, --user-name NAME     Custom user name (default: a2a-deployment-user)"
    echo "  -e, --environment ENV    Environment (dev|staging|prod) [default: prod]"
    echo "  -r, --region REGION      AWS region [default: us-east-1]"
    echo "  -d, --delete            Delete IAM resources instead of create"
    echo "  -h, --help              Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0                               # Create role only"
    echo "  $0 --create-user                 # Create role and user"
    echo "  $0 --create-user --user-name devops-user"
    echo "  $0 --delete                      # Delete all resources"
    exit 0
}

# Parse arguments
CREATE_USER="false"
USER_NAME="a2a-deployment-user"
DELETE_MODE="false"

while [[ $# -gt 0 ]]; do
    case $1 in
        -u|--create-user)
            CREATE_USER="true"
            shift
            ;;
        -n|--user-name)
            USER_NAME="$2"
            shift 2
            ;;
        -e|--environment)
            ENVIRONMENT="$2"
            shift 2
            ;;
        -r|--region)
            AWS_REGION="$2"
            shift 2
            ;;
        -d|--delete)
            DELETE_MODE="true"
            shift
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

# Validate inputs
if ! validate_environment "$ENVIRONMENT"; then
    exit 1
fi

if ! validate_aws_region "$AWS_REGION"; then
    exit 1
fi

# Validate user name format
if [[ ! "$USER_NAME" =~ ^[a-zA-Z0-9._-]+$ ]]; then
    log_error "Invalid user name format: $USER_NAME"
    exit 1
fi

# Delete IAM resources
delete_iam_resources() {
    log_warning "Deleting IAM resources for environment: $ENVIRONMENT"
    
    # Confirm deletion
    read -p "⚠️  This will delete all IAM roles and users for $ENVIRONMENT. Continue? (yes/no) " -r
    if [[ ! "$REPLY" == "yes" ]]; then
        log_info "Deletion cancelled"
        return 0
    fi
    
    # Delete CloudFormation stack
    if aws cloudformation describe-stacks --stack-name "$STACK_NAME" --region "$AWS_REGION" &> /dev/null; then
        log_info "Deleting CloudFormation stack: $STACK_NAME"
        
        aws cloudformation delete-stack \
            --stack-name "$STACK_NAME" \
            --region "$AWS_REGION"
        
        log_info "Waiting for stack deletion to complete..."
        aws cloudformation wait stack-delete-complete \
            --stack-name "$STACK_NAME" \
            --region "$AWS_REGION" || true
        
        log_success "IAM resources deleted successfully"
    else
        log_warning "Stack $STACK_NAME not found"
    fi
    
    return 0
}

# Create IAM resources
create_iam_resources() {
    log_info "Creating IAM resources for environment: $ENVIRONMENT"
    
    # Check if template exists
    if [ ! -f "$TEMPLATE_FILE" ]; then
        log_error "CloudFormation template not found: $TEMPLATE_FILE"
        return 1
    fi
    
    # Deploy CloudFormation stack
    log_info "Deploying CloudFormation stack: $STACK_NAME"
    
    local create_user_param="false"
    if [ "$CREATE_USER" = "true" ]; then
        create_user_param="true"
        log_info "Will create IAM user: ${ENVIRONMENT}-${USER_NAME}"
    fi
    
    if ! aws cloudformation deploy \
        --template-file "$TEMPLATE_FILE" \
        --stack-name "$STACK_NAME" \
        --parameter-overrides \
            Environment="$ENVIRONMENT" \
            DeploymentUserName="$USER_NAME" \
            CreateDeploymentUser="$create_user_param" \
        --capabilities CAPABILITY_NAMED_IAM \
        --region "$AWS_REGION" \
        --no-fail-on-empty-changeset; then
        log_error "Failed to deploy CloudFormation stack"
        return 1
    fi
    
    log_success "IAM resources created successfully"
    
    # Get outputs
    local deployment_role_arn
    deployment_role_arn=$(get_stack_output "$STACK_NAME" "DeploymentRoleArn")
    
    local apprunner_role_arn
    apprunner_role_arn=$(get_stack_output "$STACK_NAME" "AppRunnerServiceRoleArn")
    
    echo ""
    echo "========================================"
    echo "IAM Setup Complete"
    echo "========================================"
    echo "Deployment Role ARN: $deployment_role_arn"
    echo "App Runner Service Role ARN: $apprunner_role_arn"
    
    if [ "$CREATE_USER" = "true" ]; then
        local user_arn
        user_arn=$(get_stack_output "$STACK_NAME" "DeploymentUserArn")
        
        local credentials_secret_arn
        credentials_secret_arn=$(get_stack_output "$STACK_NAME" "DeploymentCredentialsSecretArn")
        
        echo "Deployment User ARN: $user_arn"
        echo "Credentials Secret ARN: $credentials_secret_arn"
        echo ""
        echo "To configure AWS CLI with the new user:"
        echo "aws configure set aws_access_key_id \$(aws secretsmanager get-secret-value --secret-id ${ENVIRONMENT}-a2a-deployment-credentials --query 'SecretString' --output text | jq -r .AccessKeyId)"
        echo "aws configure set aws_secret_access_key \$(aws secretsmanager get-secret-value --secret-id ${ENVIRONMENT}-a2a-deployment-credentials --query 'SecretString' --output text | jq -r .SecretAccessKey)"
    else
        echo ""
        echo "To assume the deployment role:"
        echo "aws sts assume-role --role-arn $deployment_role_arn --role-session-name a2a-deployment --external-id ${ENVIRONMENT}-a2a-deployment"
    fi
    
    echo ""
    echo "Next steps:"
    echo "1. Configure your AWS CLI with the credentials above"
    echo "2. Test access: aws sts get-caller-identity"
    echo "3. Run deployment: ./scripts/deploy.sh"
    echo "========================================"
    
    return 0
}

# Test IAM permissions
test_iam_permissions() {
    log_info "Testing IAM permissions..."
    
    # Test basic AWS access
    if ! aws sts get-caller-identity &> /dev/null; then
        log_error "Cannot access AWS. Check your credentials"
        return 1
    fi
    
    # Test required permissions
    local services=("apprunner" "ecr" "cloudformation" "ec2" "logs" "cloudwatch" "sns")
    local failed_services=()
    
    for service in "${services[@]}"; do
        case "$service" in
            "apprunner")
                if ! aws apprunner list-services --region "$AWS_REGION" &> /dev/null; then
                    failed_services+=("$service")
                fi
                ;;
            "ecr")
                if ! aws ecr describe-repositories --region "$AWS_REGION" &> /dev/null; then
                    failed_services+=("$service")
                fi
                ;;
            "cloudformation")
                if ! aws cloudformation list-stacks --region "$AWS_REGION" &> /dev/null; then
                    failed_services+=("$service")
                fi
                ;;
            "ec2")
                if ! aws ec2 describe-vpcs --region "$AWS_REGION" &> /dev/null; then
                    failed_services+=("$service")
                fi
                ;;
            "logs")
                if ! aws logs describe-log-groups --region "$AWS_REGION" &> /dev/null; then
                    failed_services+=("$service")
                fi
                ;;
            "cloudwatch")
                if ! aws cloudwatch list-metrics --region "$AWS_REGION" &> /dev/null; then
                    failed_services+=("$service")
                fi
                ;;
            "sns")
                if ! aws sns list-topics --region "$AWS_REGION" &> /dev/null; then
                    failed_services+=("$service")
                fi
                ;;
        esac
    done
    
    if [ ${#failed_services[@]} -eq 0 ]; then
        log_success "All required permissions are available"
        return 0
    else
        log_error "Missing permissions for services: ${failed_services[*]}"
        log_error "Please ensure your IAM user/role has the required policies"
        return 1
    fi
}

# Main function
main() {
    display_header "IAM Setup"
    
    # Check prerequisites (minimal for IAM operations)
    if ! command -v aws &> /dev/null; then
        log_error "AWS CLI is not installed"
        exit 1
    fi
    
    if ! aws sts get-caller-identity &> /dev/null; then
        log_error "Not logged in to AWS. Run 'aws configure' first"
        exit 1
    fi
    
    # Validate inputs
    if ! validate_environment "$ENVIRONMENT"; then
        exit 1
    fi
    
    if ! validate_aws_region "$AWS_REGION"; then
        exit 1
    fi
    
    # Execute requested operation
    if [ "$DELETE_MODE" = "true" ]; then
        if ! delete_iam_resources; then
            exit 1
        fi
    else
        if ! create_iam_resources; then
            exit 1
        fi
        
        # Test permissions if we just created them
        log_info "Testing newly created permissions..."
        if ! test_iam_permissions; then
            log_warning "Some permissions may not be immediately available. Wait a few minutes and try again."
        fi
    fi
}

# Run main function
main "$@"