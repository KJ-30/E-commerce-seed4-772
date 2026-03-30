#!/bin/bash
set -euo pipefail

AWS_REGION="${AWS_REGION:-us-east-1}"
ECR_REPOSITORY_URI="${ECR_REPOSITORY_URI}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
APP_RUNNER_SERVICE_NAME="${APP_RUNNER_SERVICE_NAME:-e-commerce-backend}"

FULL_IMAGE_URI="${ECR_REPOSITORY_URI}:${IMAGE_TAG}"

echo "=========================================="
echo "Deploying to AWS App Runner"
echo "=========================================="
echo "Region: ${AWS_REGION}"
echo "ECR Repository: ${ECR_REPOSITORY_URI}"
echo "Image Tag: ${IMAGE_TAG}"
echo "Full Image URI: ${FULL_IMAGE_URI}"
echo "App Runner Service: ${APP_RUNNER_SERVICE_NAME}"
echo "=========================================="

echo "Checking if App Runner service exists..."
SERVICE_EXISTS=$(aws apprunner list-services --region "${AWS_REGION}" \
    --query "ServiceSummaryList[?ServiceName=='${APP_RUNNER_SERVICE_NAME}'].ServiceName" \
    --output text 2>/dev/null || echo "")

if [ -z "${SERVICE_EXISTS}" ] || [ "${SERVICE_EXISTS}" = "None" ]; then
    echo "Creating new App Runner service..."
    
    aws apprunner create-service \
        --region "${AWS_REGION}" \
        --service-name "${APP_RUNNER_SERVICE_NAME}" \
        --source-configuration "ImageRepository={ImageIdentifier=${FULL_IMAGE_URI},ImageRepositoryType=ECR,ImageConfiguration={Port=8000,StartCommand=/app/start.sh}},AutoDeploymentsEnabled=true" \
        --instance-configuration "Cpu=1,Memory=2GB" \
        --health-check-configuration "Protocol=HTTP,Path=/,Interval=30,Timeout=10,HealthyThreshold=3,UnhealthyThreshold=5" \
        --auto-scaling-configuration-arn "" \
        --tags "Key=Project,Value=E-commerce" "Key=Environment,Value=Production" || {
            echo "Error: Failed to create App Runner service"
            exit 1
        }
    
    echo "App Runner service created successfully!"
else
    echo "Updating existing App Runner service..."
    
    aws apprunner update-service \
        --region "${AWS_REGION}" \
        --service-arn "$(aws apprunner describe-service --service-name "${APP_RUNNER_SERVICE_NAME}" --region "${AWS_REGION}" --query 'Service.ServiceArn' --output text)" \
        --source-configuration "ImageRepository={ImageIdentifier=${FULL_IMAGE_URI},ImageRepositoryType=ECR,ImageConfiguration={Port=8000,StartCommand=/app/start.sh}},AutoDeploymentsEnabled=true" || {
            echo "Error: Failed to update App Runner service"
            exit 1
        }
    
    echo "App Runner service update initiated successfully!"
fi

echo "Waiting for deployment to complete..."
MAX_WAIT=600
WAIT_INTERVAL=30
ELAPSED=0

while [ $ELAPSED -lt $MAX_WAIT ]; do
    SERVICE_STATUS=$(aws apprunner describe-service \
        --service-name "${APP_RUNNER_SERVICE_NAME}" \
        --region "${AWS_REGION}" \
        --query 'Service.Status' \
        --output text 2>/dev/null || echo "UNKNOWN")
    
    echo "Current service status: ${SERVICE_STATUS}"
    
    case "${SERVICE_STATUS}" in
        "RUNNING")
            echo "Deployment completed successfully! Service is RUNNING."
            break
            ;;
        "CREATE_FAILED"|"UPDATE_FAILED")
            echo "Error: Deployment failed with status ${SERVICE_STATUS}"
            exit 1
            ;;
        *)
            echo "Waiting for deployment... (${ELAPSED}s / ${MAX_WAIT}s)"
            sleep ${WAIT_INTERVAL}
            ELAPSED=$((ELAPSED + WAIT_INTERVAL))
            ;;
    esac
done

if [ $ELAPSED -ge $MAX_WAIT ]; then
    echo "Warning: Deployment timeout reached. Please check the AWS Console for status."
fi

SERVICE_URL=$(aws apprunner describe-service \
    --service-name "${APP_RUNNER_SERVICE_NAME}" \
    --region "${AWS_REGION}" \
    --query 'Service.ServiceUrl' \
    --output text 2>/dev/null || echo "")

if [ -n "${SERVICE_URL}" ] && [ "${SERVICE_URL}" != "None" ]; then
    echo "=========================================="
    echo "Deployment Complete!"
    echo "Service URL: https://${SERVICE_URL}"
    echo "Health Check: https://${SERVICE_URL}/"
    echo "API Docs: https://${SERVICE_URL}/docs"
    echo "=========================================="
fi

echo "Zero-downtime deployment completed successfully!"
