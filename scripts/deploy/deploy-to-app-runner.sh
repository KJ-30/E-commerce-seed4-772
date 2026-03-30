#!/bin/bash
set -e

# Load environment variables
if [ -f .env ]; then
    source .env
fi

# Required environment variables
: "${AWS_REGION:?AWS_REGION is required}"
: "${ECR_REPOSITORY_URI:?ECR_REPOSITORY_URI is required}"
: "${IMAGE_TAG:?IMAGE_TAG is required}"

# App Runner configuration
SERVICE_NAME="fastapi-ecommerce-service"
echo "Deploying to AWS App Runner..."
echo "Region: ${AWS_REGION}"
echo "Service Name: ${SERVICE_NAME}"
echo "Image: ${IMAGE_TAG}"

# Extract ECR repository ARN for IAM role
ECR_REPO_NAME=$(echo "${ECR_REPOSITORY_URI}" | cut -d'/' -f2-)

# Create or get App Runner service role
ROLE_NAME="AppRunnerECRAccessRole"
ROLE_POLICY_NAME="AppRunnerECRAccessPolicy"

# Check if role exists
ROLE_EXISTS=$(aws iam get-role --role-name "${ROLE_NAME}" 2>/dev/null || echo "")

if [ -z "${ROLE_EXISTS}" ]; then
    echo "Creating IAM role for App Runner ECR access..."
    # Create trust policy for App Runner
    cat > /tmp/trust-policy.json << EOF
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
        --role-name "${ROLE_NAME}" \
        --assume-role-policy-document file:///tmp/trust-policy.json \
        --description "Allows App Runner to access ECR repositories"
    
    # Attach policy to role
    cat > /tmp/role-policy.json << EOF
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "ecr:GetDownloadUrlForLayer",
                "ecr:BatchGetImage",
                "ecr:BatchCheckLayerAvailability",
                "ecr:GetAuthorizationToken"
            ],
            "Resource": "*"
        }
    ]
}
EOF
    aws iam put-role-policy \
        --role-name "${ROLE_NAME}" \
        --policy-name "${ROLE_POLICY_NAME}" \
        --policy-document file:///tmp/role-policy.json
    echo "Waiting for role propagation..."
    sleep 10
else
    echo "IAM role ${ROLE_NAME} already exists"
fi

# Get role ARN
ROLE_ARN=$(aws iam get-role --role-name "${ROLE_NAME}" --query "Role.Arn" --output text)

# Check if App Runner service exists
SERVICE_EXISTS=$(aws apprunner list-services --region ${AWS_REGION} --query "ServiceSummaryList[?ServiceName=='${SERVICE_NAME}'].ServiceName" --output text)

# Authentication configuration with instance role
AUTH_CONFIG=""
if [ -n "${ROLE_ARN}" ]; then
    AUTH_CONFIG=",\"AuthenticationConfiguration\":{\"AccessRoleArn\":\"${ROLE_ARN}\"}"
fi

if [ -z "${SERVICE_EXISTS}" ]; then
    echo "Creating new App Runner service..."
    aws apprunner create-service \
        --region ${AWS_REGION} \
        --service-name ${SERVICE_NAME} \
        --source-configuration "{
            \"ImageRepository\": {
                \"ImageIdentifier\": \"${IMAGE_TAG}\",
                \"ImageConfiguration\": {
                    \"Port\": \"8000\",
                    \"RuntimeEnvironmentVariables\": {
                        \"PORT\": \"8000\"
                    }
                },
                \"ImageRepositoryType\": \"ECR\"
            },
            \"AutoDeploymentsEnabled\": true
        }${AUTH_CONFIG}" \
        --instance-configuration "{
            \"Cpu\": \"1024\",
            \"Memory\": \"2048\"
        }"
    echo "Service creation initiated. Waiting for deployment to complete..."
else
    echo "Updating existing App Runner service..."
    aws apprunner update-service \
        --region ${AWS_REGION} \
        --service-arn $(aws apprunner list-services --region ${AWS_REGION} --query "ServiceSummaryList[?ServiceName=='${SERVICE_NAME}'].ServiceArn" --output text) \
        --source-configuration "{
            \"ImageRepository\": {
                \"ImageIdentifier\": \"${IMAGE_TAG}\",
                \"ImageConfiguration\": {
                    \"Port\": \"8000\",
                    \"RuntimeEnvironmentVariables\": {
                        \"PORT\": \"8000\"
                    }
                },
                \"ImageRepositoryType\": \"ECR\"
            },
            \"AutoDeploymentsEnabled\": true
        }${AUTH_CONFIG}"
    echo "Service update initiated. Waiting for deployment to complete..."
fi

echo "Deployment triggered successfully!"
echo "You can monitor the deployment status in the AWS App Runner console."
