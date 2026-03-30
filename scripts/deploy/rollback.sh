#!/bin/bash
set -e

# Rollback Script for AWS App Runner
# This script rolls back the App Runner service to a previous image

SERVICE_NAME="${SERVICE_NAME:-e-commerce-backend}"
AWS_REGION="${AWS_REGION:-ap-southeast-1}"
ROLLBACK_TAG="${ROLLBACK_TAG:-}"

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

# List available images
list_available_images() {
    local ecr_repository=$1
    
    log_info "Available images in repository:"
    aws ecr describe-images \
        --repository-name "$ecr_repository" \
        --region "$AWS_REGION" \
        --query 'imageDetails[*].{Tag:imageTags[0],PushedAt:imagePushedAt,Size:imageSizeInBytes}' \
        --output table \
        | head -20
}

# Rollback to specific tag
rollback_to_tag() {
    local service_arn=$1
    local tag=$2
    
    log_info "Rolling back to tag: $tag"
    
    # Get current configuration
    SERVICE_CONFIG=$(aws apprunner describe-service \
        --service-arn "$service_arn" \
        --region "$AWS_REGION" \
        --output json)
    
    # Extract repository URI and construct full image URI
    IMAGE_URI=$(echo "$SERVICE_CONFIG" | jq -r '.Service.SourceConfiguration.ImageRepository.ImageIdentifier')
    REPOSITORY_URI=$(echo "$IMAGE_URI" | cut -d':' -f1)
    NEW_IMAGE_URI="${REPOSITORY_URI}:${tag}"
    
    ROLE_ARN=$(echo "$SERVICE_CONFIG" | jq -r '.Service.SourceConfiguration.AuthenticationConfiguration.AccessRoleArn')
    
    # Get current environment variables
    ENV_VARS=$(echo "$SERVICE_CONFIG" | jq '.Service.SourceConfiguration.ImageRepository.ImageConfiguration.RuntimeEnvironmentVariables // {}')
    
    log_info "New image URI: $NEW_IMAGE_URI"
    
    # Create update configuration
    cat > /tmp/rollback-config.json <<EOF
{
  "SourceConfiguration": {
    "ImageRepository": {
      "ImageIdentifier": "$NEW_IMAGE_URI",
      "ImageRepositoryType": "ECR",
      "ImageConfiguration": {
        "RuntimeEnvironmentVariables": $ENV_VARS
      }
    },
    "AutoDeploymentsEnabled": true,
    "AuthenticationConfiguration": {
      "AccessRoleArn": "$ROLE_ARN"
    }
  }
}
EOF
    
    # Update service
    aws apprunner update-service \
        --service-arn "$service_arn" \
        --region "$AWS_REGION" \
        --cli-input-json file:///tmp/rollback-config.json
    
    log_success "Rollback initiated."
    
    # Wait for rollback to complete
    log_info "Waiting for rollback to complete..."
    aws apprunner wait service-updated \
        --service-arn "$service_arn" \
        --region "$AWS_REGION" || true
    
    log_success "Rollback completed successfully!"
}

# Show usage
show_usage() {
    cat << EOF
Usage: $0 [OPTIONS]

Options:
    -t, --tag TAG       Rollback to specific tag
    -l, --list          List available images
    -h, --help          Show this help message

Examples:
    $0 --list                           # List available images
    $0 --tag main-abc123                # Rollback to specific tag
    ROLLBACK_TAG=main-abc123 $0         # Using environment variable

EOF
}

# Main function
main() {
    echo "========================================"
    echo "  AWS App Runner Rollback"
    echo "========================================"
    
    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            -t|--tag)
                ROLLBACK_TAG="$2"
                shift 2
                ;;
            -l|--list)
                SERVICE_ARN=$(get_service_arn)
                SERVICE_CONFIG=$(aws apprunner describe-service \
                    --service-arn "$SERVICE_ARN" \
                    --region "$AWS_REGION" \
                    --output json)
                IMAGE_URI=$(echo "$SERVICE_CONFIG" | jq -r '.Service.SourceConfiguration.ImageRepository.ImageIdentifier')
                REPOSITORY_NAME=$(echo "$IMAGE_URI" | cut -d'/' -f2 | cut -d':' -f1)
                list_available_images "$REPOSITORY_NAME"
                exit 0
                ;;
            -h|--help)
                show_usage
                exit 0
                ;;
            *)
                log_error "Unknown option: $1"
                show_usage
                exit 1
                ;;
        esac
    done
    
    if [ -z "$ROLLBACK_TAG" ]; then
        log_error "Rollback tag not specified. Use -t or --tag option."
        show_usage
        exit 1
    fi
    
    SERVICE_ARN=$(get_service_arn)
    log_info "Service ARN: $SERVICE_ARN"
    log_info "Rollback tag: $ROLLBACK_TAG"
    
    rollback_to_tag "$SERVICE_ARN" "$ROLLBACK_TAG"
    
    echo ""
    echo "========================================"
    echo "  Rollback Complete"
    echo "========================================"
}

main "$@"
