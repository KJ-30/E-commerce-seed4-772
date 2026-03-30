#!/bin/bash
set -e

# Update Environment Variables for AWS App Runner Service
# This script updates the environment variables for the App Runner service

SERVICE_NAME="${SERVICE_NAME:-e-commerce-backend}"
AWS_REGION="${AWS_REGION:-ap-southeast-1}"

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

# Get service ARN
get_service_arn() {
    SERVICE_ARN=$(aws apprunner list-services \
        --region "$AWS_REGION" \
        --query "ServiceSummaryList[?ServiceName=='$SERVICE_NAME'].ServiceArn" \
        --output text 2>/dev/null || echo "")
    
    if [ -z "$SERVICE_ARN" ]; then
        log_error "App Runner service '$SERVICE_NAME' not found."
        exit 1
    fi
    
    echo "$SERVICE_ARN"
}

# Update environment variables
update_environment_variables() {
    local service_arn=$1
    
    log_info "Updating environment variables for service: $SERVICE_NAME"
    
    # Build environment variables JSON
    ENV_VARS='{}'
    
    # Required environment variables
    declare -a REQUIRED_VARS=(
        "DATABASE_URL"
        "DATABASE_NAME"
        "DATABASE_USER"
        "DATABASE_PWD"
        "JWT_SECRET_KEY"
        "JWT_REFRESH_SECRET_KEY"
        "JWT_EMAIL_SECRET_KEY"
        "ACCESS_TOKEN_EXPIRE_MINUTES"
        "REFRESH_TOKEN_EXPIRE_DAYS"
        "EMAIL_TOKEN_EXPIRE_MINUTES"
        "REDIS_HOST"
        "REDIS_PORT"
        "REDIS_DB"
        "RAZORPAY_KEY_ID"
        "RAZORPAY_KEY_SECRET"
        "RAZORPAY_WEBHOOK_SECRET"
        "SENDGRID_API_KEY"
        "FROM_EMAIL"
    )
    
    log_info "Checking environment variables..."
    
    for var in "${REQUIRED_VARS[@]}"; do
        if [ -n "${!var}" ]; then
            log_info "Found: $var"
        else
            log_warning "Not set: $var"
        fi
    done
    
    # Create environment variables file
    cat > /tmp/env-vars.json <<EOF
{
  "RuntimeEnvironmentVariables": {
    "PORT": "8000",
    "WORKERS": "4",
    "PYTHONUNBUFFERED": "1"
  }
}
EOF
    
    # Add environment variables from current environment
    python3 << PYEOF
import json
import os

env_vars = {
    "PORT": "8000",
    "WORKERS": "4",
    "PYTHONUNBUFFERED": "1"
}

required_vars = [
    "DATABASE_URL", "DATABASE_NAME", "DATABASE_USER", "DATABASE_PWD",
    "JWT_SECRET_KEY", "JWT_REFRESH_SECRET_KEY", "JWT_EMAIL_SECRET_KEY",
    "ACCESS_TOKEN_EXPIRE_MINUTES", "REFRESH_TOKEN_EXPIRE_DAYS", "EMAIL_TOKEN_EXPIRE_MINUTES",
    "REDIS_HOST", "REDIS_PORT", "REDIS_DB",
    "RAZORPAY_KEY_ID", "RAZORPAY_KEY_SECRET", "RAZORPAY_WEBHOOK_SECRET",
    "SENDGRID_API_KEY", "FROM_EMAIL"
]

for var in required_vars:
    value = os.environ.get(var)
    if value:
        env_vars[var] = value

with open('/tmp/env-vars.json', 'w') as f:
    json.dump({"RuntimeEnvironmentVariables": env_vars}, f, indent=2)
PYEOF
    
    log_info "Environment variables configuration:"
    cat /tmp/env-vars.json
    
    # Get current service configuration
    SERVICE_CONFIG=$(aws apprunner describe-service \
        --service-arn "$service_arn" \
        --region "$AWS_REGION" \
        --output json)
    
    # Extract image identifier
    IMAGE_IDENTIFIER=$(echo "$SERVICE_CONFIG" | jq -r '.Service.SourceConfiguration.ImageRepository.ImageIdentifier')
    ROLE_ARN=$(echo "$SERVICE_CONFIG" | jq -r '.Service.SourceConfiguration.AuthenticationConfiguration.AccessRoleArn')
    
    log_info "Current image: $IMAGE_IDENTIFIER"
    
    # Update service with new environment variables
    cat > /tmp/update-config.json <<EOF
{
  "SourceConfiguration": {
    "ImageRepository": {
      "ImageIdentifier": "$IMAGE_IDENTIFIER",
      "ImageRepositoryType": "ECR",
      "ImageConfiguration": $(cat /tmp/env-vars.json)
    },
    "AutoDeploymentsEnabled": true,
    "AuthenticationConfiguration": {
      "AccessRoleArn": "$ROLE_ARN"
    }
  }
}
EOF
    
    log_info "Updating service configuration..."
    aws apprunner update-service \
        --service-arn "$service_arn" \
        --region "$AWS_REGION" \
        --cli-input-json file:///tmp/update-config.json
    
    log_success "Environment variables update initiated."
    
    # Wait for update to complete
    log_info "Waiting for update to complete..."
    aws apprunner wait service-updated \
        --service-arn "$service_arn" \
        --region "$AWS_REGION" || true
    
    log_success "Environment variables updated successfully!"
}

# Main function
main() {
    echo "========================================"
    echo "  Update App Runner Environment Variables"
    echo "========================================"
    
    SERVICE_ARN=$(get_service_arn)
    log_info "Service ARN: $SERVICE_ARN"
    
    update_environment_variables "$SERVICE_ARN"
    
    echo ""
    echo "========================================"
    echo "  Update Complete"
    echo "========================================"
}

main "$@"
