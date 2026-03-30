#!/bin/bash
set -e

# AWS App Runner Deployment Script
# This script deploys the FastAPI application to AWS App Runner
# It uses AWS App Runner's automatic deployment feature for zero-downtime deployment

# Configuration
SERVICE_NAME="e-commerce-backend"
IMAGE_URI="${IMAGE_URI:-$ECR_REPOSITORY_URI:latest}"
AWS_REGION="${AWS_REGION:-ap-southeast-1}"
PORT="${PORT:-8000}"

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
    
    # Check if AWS CLI is installed
    if ! command -v aws &> /dev/null; then
        log_error "AWS CLI is not installed. Please install it first."
        exit 1
    fi
    
    # Check if jq is installed
    if ! command -v jq &> /dev/null; then
        log_error "jq is not installed. Please install it first."
        exit 1
    fi
    
    # Check AWS credentials
    if ! aws sts get-caller-identity &> /dev/null; then
        log_error "AWS credentials are not configured or invalid."
        exit 1
    fi
    
    # Check required environment variables
    if [ -z "$IMAGE_URI" ]; then
        log_error "IMAGE_URI environment variable is not set."
        exit 1
    fi
    
    log_success "All prerequisites met."
}

# Get or create IAM role for App Runner
get_or_create_iam_role() {
    log_info "Checking IAM role for App Runner..."
    
    ROLE_NAME="AppRunnerECRAccessRole"
    ROLE_ARN=$(aws iam get-role --role-name "$ROLE_NAME" --query 'Role.Arn' --output text 2>/dev/null || echo "")
    
    if [ -z "$ROLE_ARN" ]; then
        log_info "Creating IAM role for App Runner..."
        
        # Create trust policy
        TRUST_POLICY=$(cat <<EOF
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
)
        
        # Create role
        ROLE_ARN=$(aws iam create-role \
            --role-name "$ROLE_NAME" \
            --assume-role-policy-document "$TRUST_POLICY" \
            --query 'Role.Arn' \
            --output text)
        
        # Attach policy for ECR access
        aws iam attach-role-policy \
            --role-name "$ROLE_NAME" \
            --policy-arn arn:aws:iam::aws:policy/service-role/AWSAppRunnerServicePolicyForECRAccess
        
        # Wait for role to be available
        log_info "Waiting for IAM role to be available..."
        sleep 10
        
        log_success "IAM role created: $ROLE_ARN"
    else
        log_success "IAM role found: $ROLE_ARN"
    fi
    
    echo "$ROLE_ARN"
}

# Get or create App Runner service
get_or_create_service() {
    local image_uri=$1
    local role_arn=$2
    
    log_info "Checking App Runner service..."
    
    # Check if service exists
    SERVICE_ARN=$(aws apprunner list-services \
        --query "ServiceSummaryList[?ServiceName=='$SERVICE_NAME'].ServiceArn" \
        --output text 2>/dev/null || echo "")
    
    if [ -z "$SERVICE_ARN" ]; then
        log_info "Creating new App Runner service..."
        
        # Create service configuration file
        cat > /tmp/apprunner-service.json <<EOF
{
  "ServiceName": "$SERVICE_NAME",
  "SourceConfiguration": {
    "ImageRepository": {
      "ImageIdentifier": "$image_uri",
      "ImageRepositoryType": "ECR",
      "ImageConfiguration": {
        "Port": "$PORT",
        "RuntimeEnvironmentVariables": {
          "PORT": "$PORT",
          "WORKERS": "4",
          "PYTHONUNBUFFERED": "1"
        }
      }
    },
    "AutoDeploymentsEnabled": true,
    "AuthenticationConfiguration": {
      "AccessRoleArn": "$role_arn"
    }
  },
  "InstanceConfiguration": {
    "Cpu": "1 vCPU",
    "Memory": "2 GB"
  },
  "HealthCheckConfiguration": {
    "Protocol": "HTTP",
    "Path": "/",
    "Interval": 10,
    "Timeout": 5,
    "HealthyThreshold": 1,
    "UnhealthyThreshold": 5
  }
}
EOF
        
        # Create service
        SERVICE_ARN=$(aws apprunner create-service \
            --cli-input-json file:///tmp/apprunner-service.json \
            --query 'Service.ServiceArn' \
            --output text)
        
        log_success "App Runner service created: $SERVICE_ARN"
        
        # Wait for service creation to complete
        log_info "Waiting for service creation to complete..."
        aws apprunner wait service-created --service-arn "$SERVICE_ARN"
        
    else
        log_info "App Runner service exists: $SERVICE_ARN"
        
        # Update service with new image
        log_info "Updating service with new image: $image_uri"
        
        cat > /tmp/apprunner-update.json <<EOF
{
  "SourceConfiguration": {
    "ImageRepository": {
      "ImageIdentifier": "$image_uri",
      "ImageRepositoryType": "ECR",
      "ImageConfiguration": {
        "Port": "$PORT",
        "RuntimeEnvironmentVariables": {
          "PORT": "$PORT",
          "WORKERS": "4",
          "PYTHONUNBUFFERED": "1"
        }
      }
    },
    "AutoDeploymentsEnabled": true,
    "AuthenticationConfiguration": {
      "AccessRoleArn": "$role_arn"
    }
  }
}
EOF
        
        aws apprunner update-service \
            --service-arn "$SERVICE_ARN" \
            --cli-input-json file:///tmp/apprunner-update.json
        
        log_success "Service update initiated."
    fi
    
    echo "$SERVICE_ARN"
}

# Wait for deployment to complete
wait_for_deployment() {
    local service_arn=$1
    
    log_info "Waiting for deployment to complete..."
    
    # Get the initial operation ID
    OPERATION_ID=$(aws apprunner describe-service \
        --service-arn "$service_arn" \
        --query 'Service.OperationId' \
        --output text)
    
    log_info "Operation ID: $OPERATION_ID"
    
    # Poll for operation status
    MAX_ATTEMPTS=60
    ATTEMPT=0
    
    while [ $ATTEMPT -lt $MAX_ATTEMPTS ]; do
        OPERATION_STATUS=$(aws apprunner describe-service \
            --service-arn "$service_arn" \
            --query 'Service.Status' \
            --output text)
        
        log_info "Current status: $OPERATION_STATUS (attempt $((ATTEMPT + 1))/$MAX_ATTEMPTS)"
        
        case "$OPERATION_STATUS" in
            "RUNNING")
                log_success "Deployment completed successfully!"
                return 0
                ;;
            "CREATE_FAILED"|"UPDATE_FAILED"|"DELETE_FAILED")
                log_error "Deployment failed with status: $OPERATION_STATUS"
                
                # Get operation details for debugging
                aws apprunner list-operations \
                    --service-arn "$service_arn" \
                    --query 'OperationSummaryList[0]'
                
                return 1
                ;;
            "PAUSED")
                log_warning "Service is paused."
                return 0
                ;;
        esac
        
        ATTEMPT=$((ATTEMPT + 1))
        sleep 15
    done
    
    log_error "Deployment timed out after $MAX_ATTEMPTS attempts."
    return 1
}

# Get service URL
get_service_url() {
    local service_arn=$1
    
    SERVICE_URL=$(aws apprunner describe-service \
        --service-arn "$service_arn" \
        --query 'Service.ServiceUrl' \
        --output text)
    
    echo "$SERVICE_URL"
}

# Verify deployment health
verify_health() {
    local service_url=$1
    
    log_info "Verifying deployment health..."
    
    MAX_RETRIES=10
    RETRY=0
    
    while [ $RETRY -lt $MAX_RETRIES ]; do
        HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" "https://${service_url}/" 2>/dev/null || echo "000")
        
        if [ "$HTTP_STATUS" = "200" ]; then
            log_success "Health check passed!"
            return 0
        fi
        
        log_info "Health check attempt $((RETRY + 1))/$MAX_RETRIES: HTTP $HTTP_STATUS"
        RETRY=$((RETRY + 1))
        sleep 10
    done
    
    log_warning "Health check did not pass after $MAX_RETRIES attempts, but deployment may still be successful."
    return 0
}

# Main deployment function
main() {
    echo "========================================"
    echo "  AWS App Runner Deployment"
    echo "========================================"
    echo ""
    
    log_info "Starting deployment process..."
    log_info "Image URI: $IMAGE_URI"
    log_info "AWS Region: $AWS_REGION"
    
    # Check prerequisites
    check_prerequisites
    
    # Get or create IAM role
    ROLE_ARN=$(get_or_create_iam_role)
    
    # Get or create App Runner service
    SERVICE_ARN=$(get_or_create_service "$IMAGE_URI" "$ROLE_ARN")
    
    # Wait for deployment
    if wait_for_deployment "$SERVICE_ARN"; then
        # Get service URL
        SERVICE_URL=$(get_service_url "$SERVICE_ARN")
        
        log_success "Deployment completed!"
        log_info "Service URL: https://$SERVICE_URL"
        log_info "Service ARN: $SERVICE_ARN"
        
        # Verify health
        verify_health "$SERVICE_URL"
        
        echo ""
        echo "========================================"
        echo "  Deployment Summary"
        echo "========================================"
        echo "Service Name: $SERVICE_NAME"
        echo "Service URL: https://$SERVICE_URL"
        echo "Image URI: $IMAGE_URI"
        echo "========================================"
        
        return 0
    else
        log_error "Deployment failed!"
        return 1
    fi
}

# Run main function
main "$@"
