# AWS App Runner Deployment Guide

This guide walks you through deploying the A2A agent ecosystem to AWS App Runner.

## Prerequisites

1. **AWS CLI** configured with appropriate permissions
2. **Docker** installed locally
3. **OpenAI API Key** for the agents
4. **ECR Repository** for storing Docker images

## Step 1: Create ECR Repositories

Create ECR repositories for each agent:

```bash
# Create repositories
aws ecr create-repository --repository-name trending-agent
aws ecr create-repository --repository-name analyzer-agent
aws ecr create-repository --repository-name host-agent

# Get login token
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin 123456789012.dkr.ecr.us-east-1.amazonaws.com
```

## Step 2: Build and Push Docker Images

For each agent, build and push the Docker image:

### Trending Agent
```bash
cd trending-agent
docker build -t trending-agent .
docker tag trending-agent:latest 123456789012.dkr.ecr.us-east-1.amazonaws.com/trending-agent:latest
docker push 123456789012.dkr.ecr.us-east-1.amazonaws.com/trending-agent:latest
```

### Analyzer Agent
```bash
cd analyzer-agent
docker build -t analyzer-agent .
docker tag analyzer-agent:latest 123456789012.dkr.ecr.us-east-1.amazonaws.com/analyzer-agent:latest
docker push 123456789012.dkr.ecr.us-east-1.amazonaws.com/analyzer-agent:latest
```

### Host Agent
```bash
cd host-agent
docker build -t host-agent .
docker tag host-agent:latest 123456789012.dkr.ecr.us-east-1.amazonaws.com/host-agent:latest
docker push 123456789012.dkr.ecr.us-east-1.amazonaws.com/host-agent:latest
```

## Step 3: Create App Runner Services

### 3.1 Create IAM Role for App Runner

Create an IAM role with the following trust policy:

```json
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
```

Attach the `AmazonEC2ContainerRegistryReadOnly` policy to this role.

### 3.2 Deploy Trending Agent

1. Go to AWS App Runner console
2. Create service
3. Choose "Container registry"
4. Select your ECR repository: `trending-agent`
5. Use the provided `apprunner.yaml` configuration
6. Set environment variables:
   - `OPENAI_API_KEY`: Your OpenAI API key
   - `PORT`: 10020

### 3.3 Deploy Analyzer Agent

Repeat the same process for the analyzer agent:
1. Create service
2. Select ECR repository: `analyzer-agent`
3. Use the provided `apprunner.yaml` configuration
4. Set environment variables:
   - `OPENAI_API_KEY`: Your OpenAI API key
   - `PORT`: 10021

### 3.4 Deploy Host Agent

1. Create service
2. Select ECR repository: `host-agent`
3. Use the provided `apprunner.yaml` configuration
4. Set environment variables:
   - `OPENAI_API_KEY`: Your OpenAI API key
   - `PORT`: 10022
   - `TRENDING_AGENT_URL`: URL from your deployed trending agent
   - `ANALYZER_AGENT_URL`: URL from your deployed analyzer agent

## Step 4: Update Configuration

After all services are deployed:

1. **Get the App Runner URLs** from the AWS console
2. **Update the host agent** environment variables with the actual URLs
3. **Test the deployment** using the client

## Step 5: Testing

Create a test client to verify the deployment:

```bash
cd client
docker build -t client .

# Run with your deployed URLs
docker run --rm \
  -e TRENDING_AGENT_URL=https://your-trending-agent-url.apprunner.aws-region.awsapprunner.com \
  -e ANALYZER_AGENT_URL=https://your-analyzer-agent-url.apprunner.aws-region.awsapprunner.com \
  -e HOST_AGENT_URL=https://your-host-agent-url.apprunner.aws-region.awsapprunner.com \
  client
```

## Environment Variables Reference

### Trending Agent
- `OPENAI_API_KEY`: Required
- `PORT`: 10020 (set by App Runner)

### Analyzer Agent
- `OPENAI_API_KEY`: Required
- `PORT`: 10021 (set by App Runner)

### Host Agent
- `OPENAI_API_KEY`: Required
- `PORT`: 10022 (set by App Runner)
- `TRENDING_AGENT_URL`: URL of deployed trending agent
- `ANALYZER_AGENT_URL`: URL of deployed analyzer agent

## Troubleshooting

### Common Issues

1. **Health Check Failures**: Ensure the agents are responding on the correct port
2. **Environment Variables**: Verify all required environment variables are set
3. **ECR Permissions**: Ensure the App Runner service role has ECR read permissions
4. **Network Connectivity**: Check that agents can communicate with each other

### Logs

View logs in the AWS App Runner console under the "Logs" tab for each service.

## Cost Optimization

- Use appropriate instance sizes for your workload
- Consider using App Runner's auto-scaling features
- Monitor usage and adjust resources as needed

## Security Considerations

- Store sensitive environment variables in AWS Systems Manager Parameter Store
- Use IAM roles with minimal required permissions
- Enable VPC connectivity if needed for additional security
- Regularly update Docker images with security patches
