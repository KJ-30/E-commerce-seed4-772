#!/bin/bash
set -e

# AWS Resources Setup Script
# This script sets up the necessary AWS resources for the E-commerce application

# Configuration
AWS_REGION="${AWS_REGION:-ap-southeast-1}"
ECR_REPOSITORY_NAME="${ECR_REPOSITORY_NAME:-e-commerce-backend}"
SERVICE_NAME="${SERVICE_NAME:-e-commerce-backend}"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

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

# Check AWS CLI
check_aws_cli() {
    if ! command -v aws &> /dev/null; then
        log_error "AWS CLI is not installed."
        exit 1
    fi
    
    if ! aws sts get-caller-identity &> /dev/null; then
        log_error "AWS credentials are not configured."
        exit 1
    fi
    
    ACCOUNT_ID=$(aws sts get-caller-identity --query 'Account' --output text)
    log_info "AWS Account ID: $ACCOUNT_ID"
}

# Create ECR repository
create_ecr_repository() {
    log_info "Setting up ECR repository..."
    
    # Check if repository exists
    if aws ecr describe-repositories --repository-names "$ECR_REPOSITORY_NAME" --region "$AWS_REGION" &> /dev/null; then
        log_warning "ECR repository '$ECR_REPOSITORY_NAME' already exists."
    else
        log_info "Creating ECR repository: $ECR_REPOSITORY_NAME"
        aws ecr create-repository \
            --repository-name "$ECR_REPOSITORY_NAME" \
            --region "$AWS_REGION" \
            --image-scanning-configuration scanOnPush=true \
            --image-tag-mutability MUTABLE
        log_success "ECR repository created."
    fi
    
    ECR_REPOSITORY_URI="${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${ECR_REPOSITORY_NAME}"
    log_info "ECR Repository URI: $ECR_REPOSITORY_URI"
}

# Create IAM role for App Runner
create_iam_role() {
    log_info "Setting up IAM role for App Runner..."
    
    ROLE_NAME="AppRunnerECRAccessRole"
    
    # Check if role exists
    if aws iam get-role --role-name "$ROLE_NAME" &> /dev/null; then
        log_warning "IAM role '$ROLE_NAME' already exists."
    else
        log_info "Creating IAM role: $ROLE_NAME"
        
        cat > /tmp/trust-policy.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Service": "build.apprunner.amazonaws.com"
      },
      "Action": "sts:AssumeRole"
    }
  ]
}
EOF
        
        aws iam create-role \
            --role-name "$ROLE_NAME" \
            --assume-role-policy-document file:///tmp/trust-policy.json
        
        aws iam attach-role-policy \
            --role-name "$ROLE_NAME" \
            --policy-arn arn:aws:iam::aws:policy/service-role/AWSAppRunnerServicePolicyForECRAccess
        
        log_success "IAM role created."
        
        # Wait for role propagation
        log_info "Waiting for role propagation..."
        sleep 10
    fi
    
    ROLE_ARN=$(aws iam get-role --role-name "$ROLE_NAME" --query 'Role.Arn' --output text)
    log_info "IAM Role ARN: $ROLE_ARN"
}

# Create VPC Connector (optional - for connecting to RDS/Redis in VPC)
create_vpc_connector() {
    log_info "Note: If you need to connect to RDS/Redis in a VPC, you'll need to create a VPC Connector."
    log_info "This requires existing VPC, subnets, and security groups."
}

# Print summary
print_summary() {
    echo ""
    echo "========================================"
    echo "  AWS Resources Setup Summary"
    echo "========================================"
    echo "AWS Region: $AWS_REGION"
    echo "ECR Repository: $ECR_REPOSITORY_NAME"
    echo "ECR Repository URI: $ECR_REPOSITORY_URI"
    echo "IAM Role: AppRunnerECRAccessRole"
    echo "========================================"
    echo ""
    echo "Next steps:"
    echo "1. Set up the following GitHub Secrets:"
    echo "   - AWS_ACCESS_KEY_ID"
    echo "   - AWS_SECRET_ACCESS_KEY"
    echo "   - AWS_REGION (e.g., $AWS_REGION)"
    echo "   - ECR_REPOSITORY_URI (e.g., $ECR_REPOSITORY_URI)"
    echo ""
    echo "2. Configure your database (RDS) and Redis (ElastiCache) connections"
    echo "   and add them as environment variables in App Runner."
    echo ""
    echo "3. Push your code to trigger the deployment pipeline."
    echo "========================================"
}

# Main function
main() {
    echo "========================================"
    echo "  AWS Resources Setup"
    echo "========================================"
    
    check_aws_cli
    create_ecr_repository
    create_iam_role
    create_vpc_connector
    print_summary
}

main "$@"
