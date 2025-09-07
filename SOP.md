# Standard Operating Procedure (SOP)
## A2A Agents AWS App Runner Deployment

### Document Information
- **Version**: 2.0
- **Last Updated**: $(date)
- **Environment**: Production
- **Owner**: DevOps Team
- **AWS Account**: 738983679064

---

## 1. Overview

This SOP outlines the procedures for deploying, managing, and maintaining the A2A (Agent-to-Agent) ecosystem on AWS App Runner. The system consists of 4 microservices deployed with VPC isolation:

- **Client Agent** (Public): Internet-facing service with VPC connectivity for internal communication
- **Trending Agent** (Private): VPC-only service for trend discovery
- **Analyzer Agent** (Private): VPC-only service for trend analysis  
- **Host Agent** (Private): VPC-only service for orchestration

### Architecture
```
Internet
    │
    ▼
┌─────────────────┐
│   Client Agent  │ ← Public Access + VPC connectivity
│  (App Runner)   │
└─────────────────┘
    │
    ▼
┌─────────────────────────────────────────┐
│              VPC (Private)              │
│  ┌─────────────┐ ┌─────────────┐       │
│  │  Trending   │ │  Analyzer   │       │
│  │   Agent     │ │   Agent     │       │
│  │ (VPC-only)  │ │ (VPC-only)  │       │
│  └─────────────┘ └─────────────┘       │
│           │             │              │
│           └─────────────┼──────────────┘
│                         │
│  ┌─────────────────────┐ │
│  │    Host Agent       │ │
│  │    (VPC-only)       │ │
│  └─────────────────────┘ │
└─────────────────────────────────────────┘
```

---

## 2. Prerequisites

### 2.1 System Requirements
- AWS CLI v2.x installed and configured
- Docker Desktop installed and running
- Bash shell (Linux/macOS/WSL)
- Internet connectivity
- jq (JSON processor) for script operations

### 2.2 AWS Requirements
- AWS Account: **738983679064** (validated during deployment)
- IAM user/role with the following policies:
  - `AmazonEC2FullAccess`
  - `AmazonEC2ContainerRegistryFullAccess`
  - `AWSAppRunnerFullAccess`
  - `CloudFormationFullAccess`
  - `AmazonVPCFullAccess`
  - `CloudWatchFullAccess`
  - `AmazonSNSFullAccess`

### 2.3 Environment Variables
```bash
export OPENAI_API_KEY="your_openai_api_key_here"
export ENVIRONMENT="prod"  # or dev, staging
export AWS_REGION="us-east-1"
export ALARM_EMAIL="your-email@company.com"  # Optional for monitoring alerts
```

---

## 3. Deployment Procedures

### 3.1 Initial Deployment

#### Step 1: Prepare Environment
```bash
# Clone repository
git clone <repository-url>
cd A2A_quickstart_template

# Set environment variables
export OPENAI_API_KEY="your_openai_api_key_here"
export ENVIRONMENT="prod"
export AWS_REGION="us-east-1"
export ALARM_EMAIL="your-email@company.com"

# Make scripts executable
chmod +x scripts/*.sh
```

#### Step 2: Run Full Deployment
```bash
# Execute deployment script (deploys VPC, monitoring, and all services)
./scripts/deploy.sh
```

#### Step 3: Verify Deployment
```bash
# Run comprehensive validation
./scripts/validate-deployment.sh
```

### 3.2 Manual Step-by-Step Deployment

For more control, you can deploy components separately:

#### Step 1: Deploy VPC Infrastructure
```bash
# Deploy VPC, subnets, security groups, and VPC connector
aws cloudformation deploy \
    --template-file infrastructure/vpc-setup.yaml \
    --stack-name "${ENVIRONMENT}-a2a-agents-vpc" \
    --parameter-overrides Environment="${ENVIRONMENT}" \
    --capabilities CAPABILITY_IAM \
    --region "${AWS_REGION}"
```

#### Step 2: Deploy Monitoring Infrastructure
```bash
# Deploy CloudWatch logs, alarms, and dashboard
aws cloudformation deploy \
    --template-file infrastructure/monitoring.yaml \
    --stack-name "${ENVIRONMENT}-a2a-agents-monitoring" \
    --parameter-overrides \
        Environment="${ENVIRONMENT}" \
        AlarmEmail="${ALARM_EMAIL}" \
    --capabilities CAPABILITY_IAM \
    --region "${AWS_REGION}"
```

#### Step 3: Deploy Services
```bash
# Use the deployment script for services only
./scripts/deploy.sh
```

### 3.3 Update Deployment

#### Option A: Full Update (Recommended)
```bash
# Updates all services with new code and configuration
./scripts/deploy.sh
```

#### Option B: Selective Updates
```bash
# Update specific service
./scripts/update-services.sh --service client

# Update all services with new images only
./scripts/update-services.sh --service all --image-only

# Update configuration only (no code changes)
./scripts/update-services.sh --service trending-agent --config-only
```

#### Step 3: Verify Updates
```bash
# Validate the updated deployment
./scripts/validate-deployment.sh
```

### 3.4 Emergency Rollback

#### Quick Rollback
```bash
# Rollback all services to previous version
./scripts/rollback.sh --service all --force

# Rollback specific service
./scripts/rollback.sh --service client

# Rollback to specific version
./scripts/rollback.sh --service all --tag v1.0.0
```

---

## 4. Monitoring and Maintenance

### 4.1 Health Monitoring

#### CloudWatch Dashboard
Access the comprehensive dashboard:
```bash
# Get dashboard URL
aws cloudformation describe-stacks \
    --stack-name "${ENVIRONMENT}-a2a-agents-monitoring" \
    --region "${AWS_REGION}" \
    --query 'Stacks[0].Outputs[?OutputKey==`DashboardURL`].OutputValue' \
    --output text
```

#### Key Metrics Monitored
- **Request Count**: Total requests per service
- **Error Rate**: 5xx status responses
- **Latency**: Request processing time (P50, P95, P99)
- **CPU Utilization**: Resource usage per service
- **Memory Utilization**: Memory consumption
- **Active Instances**: Auto-scaling status

#### Health Check Endpoints
- Client: `https://your-client-url/.well-known/agent.json`
- Private agents: Only accessible through VPC

#### Automated Alerts
Alarms are configured for:
- Error rate > 10 errors in 5 minutes
- Average latency > 5 seconds
- Service not responding

Alerts are sent to the configured email address.

### 4.2 Log Monitoring

#### View Real-time Logs
```bash
# View logs for all services
aws logs tail /aws/apprunner/${ENVIRONMENT}-client/application --follow
aws logs tail /aws/apprunner/${ENVIRONMENT}-trending-agent/application --follow
aws logs tail /aws/apprunner/${ENVIRONMENT}-analyzer-agent/application --follow
aws logs tail /aws/apprunner/${ENVIRONMENT}-host-agent/application --follow

# View errors across all services
aws logs filter-log-events \
    --log-group-name "/aws/apprunner/${ENVIRONMENT}-client/application" \
    --filter-pattern "ERROR" \
    --start-time $(date -d '1 hour ago' +%s)000
```

#### Log Retention
- All service logs: 30 days retention
- Automatic log rotation
- Structured JSON logging for easy parsing

### 4.3 Performance Monitoring

#### Performance Targets
- Response time < 5 seconds (P95)
- Error rate < 1%
- CPU utilization < 80%
- Memory utilization < 80%
- Service availability > 99.9%

#### Automated Scaling
- **Client**: 1-3 instances (0.5 vCPU, 1 GB)
- **Private Agents**: 1-3 instances each (0.5 vCPU, 1 GB)
- Auto-scaling based on CPU and request metrics

#### Performance Analysis
```bash
# Get service metrics
aws cloudwatch get-metric-statistics \
    --namespace AWS/AppRunner \
    --metric-name RequestLatency \
    --dimensions Name=ServiceName,Value=${ENVIRONMENT}-client \
    --start-time $(date -d '1 hour ago' --iso-8601) \
    --end-time $(date --iso-8601) \
    --period 300 \
    --statistics Average,Maximum
```

---

## 5. Troubleshooting

### 5.1 Common Issues

#### Service Not Starting
**Symptoms**: Service status shows "CREATE_FAILED" or "OPERATION_IN_PROGRESS" for extended time

**Diagnosis**:
```bash
# Check service status
aws apprunner describe-service --service-arn <service-arn> --region ${AWS_REGION}

# Check recent logs
aws logs tail /aws/apprunner/${ENVIRONMENT}-<service>/application --since 1h
```

**Resolution**:
1. Verify AWS account ID (738983679064)
2. Check OPENAI_API_KEY is set or available in Secrets Manager
3. Verify ECR image exists and is accessible
4. Check VPC connector is ACTIVE
5. Validate security group rules

#### Health Check Failures
**Symptoms**: Service shows as unhealthy in App Runner console

**Diagnosis**:
```bash
# Test health endpoint
curl -f https://<service-url>/.well-known/agent.json

# Check Docker health check
docker run --rm <image> curl -f http://localhost:<port>/.well-known/agent.json
```

**Resolution**:
1. Verify health check endpoint is implemented
2. Check port configuration matches Dockerfile EXPOSE
3. Ensure application starts within health check timeout
4. Verify non-root user permissions

#### VPC Communication Issues
**Symptoms**: Client can't reach private agents, or agents can't communicate

**Diagnosis**:
```bash
# Verify VPC connector status
aws apprunner describe-vpc-connector --vpc-connector-arn <arn> --region ${AWS_REGION}

# Check security groups
aws ec2 describe-security-groups --group-ids <sg-id> --region ${AWS_REGION}

# Test connectivity from client
curl -v https://<private-agent-url>/.well-known/agent.json
```

**Resolution**:
1. Ensure VPC connector is ACTIVE
2. Verify security groups allow internal communication
3. Check egress configuration (VPC_ONLY vs VPC_AND_INTERNET)
4. Validate service URLs are using App Runner domains
5. Ensure private services use VPC_ONLY egress

#### Deployment Failures
**Symptoms**: Scripts fail with errors

**Quick Fixes**:
```bash
# Re-run with debug
bash -x ./scripts/deploy.sh

# Check prerequisites
./scripts/validate-deployment.sh

# Emergency rollback
./scripts/rollback.sh --service all --force
```

### 5.2 Emergency Procedures

#### Service Rollback (Automated)
```bash
# Rollback all services to previous version
./scripts/rollback.sh --service all --force

# Rollback specific service
./scripts/rollback.sh --service client

# Rollback to specific tag
./scripts/rollback.sh --service all --tag v1.0.0
```

#### Complete System Restart
```bash
# Method 1: Redeploy everything
./scripts/deploy.sh

# Method 2: Delete and recreate (DESTRUCTIVE)
./scripts/rollback.sh --service all --delete --force
./scripts/deploy.sh
```

#### Service Recovery Checklist
1. **Immediate Actions**
   - Check service status in App Runner console
   - Review CloudWatch alarms
   - Check recent error logs

2. **Diagnosis**
   - Run validation script: `./scripts/validate-deployment.sh`
   - Check VPC connectivity
   - Verify ECR images

3. **Recovery Options**
   - Rollback to previous version
   - Update with fix and redeploy
   - Complete service restart

#### Emergency Contacts
- **Primary**: DevOps Team
- **Secondary**: AWS Support (if infrastructure issues)
- **Escalation**: Engineering Manager

---

## 6. Security Procedures

### 6.1 Access Control

#### IAM Roles and Policies
```bash
# Minimum required IAM policies for deployment
- AmazonEC2ContainerRegistryFullAccess
- AWSAppRunnerFullAccess
- CloudFormationFullAccess
- AmazonVPCFullAccess
- CloudWatchFullAccess
- AmazonSNSFullAccess
```

#### Network Security Architecture
- **Public Access**: Only client agent accessible from internet
- **VPC Isolation**: Private agents in dedicated VPC
- **Security Groups**: Self-referencing rules for inter-service communication
- **Egress Control**: 
  - Client: VPC_AND_INTERNET (for OpenAI API access)
  - Private Agents: VPC_ONLY (no internet access)

### 6.2 Data Protection

#### Encryption in Transit
- All App Runner services use HTTPS
- Internal VPC communication encrypted
- TLS 1.2+ enforced

#### Secrets Management
```bash
# Store OpenAI API key in Secrets Manager (recommended)
aws secretsmanager create-secret \
    --name "${ENVIRONMENT}-openai-api-key" \
    --description "OpenAI API key for A2A agents" \
    --secret-string "your-openai-api-key"

# Grant App Runner access to secrets
# (Handled automatically by deployment scripts)
```

#### Container Security
- All containers run as non-root user
- Minimal base images (python:3.11-slim)
- No sensitive data in environment variables
- Health checks for runtime validation

### 6.3 Security Best Practices

#### Regular Security Tasks
- **Weekly**: Review CloudWatch logs for security events
- **Monthly**: Update base Docker images
- **Quarterly**: Review and rotate API keys
- **Annually**: Full security audit

#### Security Monitoring
```bash
# Monitor failed authentication attempts
aws logs filter-log-events \
    --log-group-name "/aws/apprunner/${ENVIRONMENT}-client/application" \
    --filter-pattern "401\|403\|unauthorized\|forbidden"

# Check for unusual traffic patterns
aws cloudwatch get-metric-statistics \
    --namespace AWS/AppRunner \
    --metric-name RequestCount \
    --start-time $(date -d '24 hours ago' --iso-8601) \
    --end-time $(date --iso-8601) \
    --period 3600 \
    --statistics Sum
```

---

## 7. Backup and Recovery

### 7.1 Configuration Backup

All configuration is stored as Infrastructure as Code:

#### Git Repository Backup
- All deployment scripts and configurations in version control
- CloudFormation templates versioned
- Docker configurations tracked

#### Infrastructure State Backup
```bash
# Export current CloudFormation templates
aws cloudformation get-template \
    --stack-name "${ENVIRONMENT}-a2a-agents-vpc" \
    > backup-vpc-$(date +%Y%m%d).yaml

aws cloudformation get-template \
    --stack-name "${ENVIRONMENT}-a2a-agents-monitoring" \
    > backup-monitoring-$(date +%Y%m%d).yaml

# Backup ECR images
for repo in client trending-agent analyzer-agent host-agent; do
    aws ecr list-images --repository-name $repo --region ${AWS_REGION}
done
```

### 7.2 Disaster Recovery

#### Recovery Objectives
- **RTO (Recovery Time Objective)**: 2 hours
- **RPO (Recovery Point Objective)**: 0 hours (stateless services)

#### Complete Recovery Procedure

**Scenario 1: Service Failure**
```bash
# Quick recovery (5-10 minutes)
./scripts/rollback.sh --service all --force
./scripts/validate-deployment.sh
```

**Scenario 2: VPC/Infrastructure Failure**
```bash
# Full infrastructure recovery (30-60 minutes)
# 1. Redeploy infrastructure
aws cloudformation deploy \
    --template-file infrastructure/vpc-setup.yaml \
    --stack-name "${ENVIRONMENT}-a2a-agents-vpc"

# 2. Redeploy services
./scripts/deploy.sh

# 3. Validate
./scripts/validate-deployment.sh
```

**Scenario 3: Complete AWS Account Issues**
```bash
# Full recovery from scratch (1-2 hours)
# 1. Configure new AWS environment
aws configure
export ENVIRONMENT="prod"
export AWS_REGION="us-east-1"

# 2. Deploy everything
./scripts/deploy.sh

# 3. Update DNS/external references if needed
```

#### Recovery Validation
```bash
# Automated validation
./scripts/validate-deployment.sh

# Manual verification
curl https://<client-url>/.well-known/agent.json
curl https://<client-url>/health
```

---

## 8. Maintenance Windows

### 8.1 Scheduled Maintenance

#### Daily Tasks (Automated)
- Health check monitoring
- Error rate tracking
- Performance metrics collection
- Automated scaling adjustments

#### Weekly Tasks
```bash
# Review system health
./scripts/validate-deployment.sh

# Check CloudWatch dashboard
# Review error logs for patterns
aws logs filter-log-events \
    --log-group-name "/aws/apprunner/${ENVIRONMENT}-client/application" \
    --filter-pattern "ERROR" \
    --start-time $(date -d '7 days ago' +%s)000

# Verify backup procedures
git status  # Ensure configurations are committed
```

#### Monthly Tasks
```bash
# Update Docker base images
# 1. Update Dockerfiles with latest python:3.11-slim
# 2. Test locally
# 3. Deploy with update script
./scripts/update-services.sh --service all --image-only

# Review costs
aws ce get-cost-and-usage \
    --time-period Start=$(date -d '1 month ago' +%Y-%m-%d),End=$(date +%Y-%m-%d) \
    --granularity MONTHLY \
    --metrics BlendedCost

# Performance review
aws cloudwatch get-metric-statistics \
    --namespace AWS/AppRunner \
    --metric-name CPUUtilization \
    --start-time $(date -d '30 days ago' --iso-8601) \
    --end-time $(date --iso-8601) \
    --period 86400 \
    --statistics Average,Maximum
```

#### Quarterly Tasks
```bash
# Disaster recovery test
# 1. Create test environment
export ENVIRONMENT="dr-test"
./scripts/deploy.sh

# 2. Validate functionality
./scripts/validate-deployment.sh

# 3. Clean up test environment
./scripts/rollback.sh --service all --delete --force

# Security audit
# - Review IAM policies
# - Check for unused resources
# - Update API keys
# - Review CloudWatch logs for security events
```

### 8.2 Maintenance Procedures

#### Zero-Downtime Updates (Preferred)
```bash
# Rolling update (no downtime)
./scripts/update-services.sh --service all

# App Runner handles traffic switching automatically
# Old instances remain until new ones are healthy
```

#### Planned Maintenance (Infrastructure Changes)
1. **Pre-Maintenance** (48 hours before)
   - Notify stakeholders via email/Slack
   - Create maintenance branch: `git checkout -b maintenance-$(date +%Y%m%d)`
   - Prepare rollback procedures
   - Test changes in dev environment

2. **During Maintenance**
   ```bash
   # Maintenance window: typically early Sunday morning
   # Monitor during deployment
   ./scripts/deploy.sh
   
   # Continuous validation
   while true; do
     ./scripts/validate-deployment.sh && break
     sleep 30
   done
   ```

3. **Post-Maintenance**
   - Verify all services are operational
   - Check error rates and performance metrics
   - Notify stakeholders of completion
   - Merge maintenance branch to main

#### Emergency Maintenance
```bash
# Immediate response procedures
# 1. Assess impact
./scripts/validate-deployment.sh

# 2. Quick fix if possible
./scripts/update-services.sh --service <affected-service>

# 3. Rollback if fix fails
./scripts/rollback.sh --service <affected-service> --force

# 4. Notify stakeholders
echo "Emergency maintenance completed" | mail -s "A2A System Status" stakeholders@company.com
```

---

## 9. Contact Information

### 9.1 Escalation Matrix

| Issue Type | Primary Contact | Secondary Contact | Escalation |
|------------|----------------|-------------------|------------|
| Service Deployment Issues | DevOps Team | AWS Support | Engineering Manager |
| VPC/Network Issues | DevOps Team | AWS Support | AWS Premium Support |
| Application Logic Issues | Development Team | DevOps Team | Engineering Manager |
| Performance Issues | DevOps Team | Development Team | Engineering Manager |
| Security Incidents | Security Team | DevOps Team | CISO |
| Cost/Billing Issues | Finance Team | DevOps Team | Finance Manager |

### 9.2 Emergency Response

**24/7 Support Channels**:
- **Primary**: DevOps Team Slack channel
- **Secondary**: devops@company.com
- **Emergency**: +1-XXX-XXX-XXXX (on-call rotation)

**AWS Support**:
- Account: 738983679064
- Support Level: Business/Enterprise
- TAM (if applicable): Contact via AWS Console

### 9.3 Service Level Agreements

| Severity | Response Time | Resolution Target | Notification |
|----------|--------------|------------------|-------------|
| P1 (Service Down) | 15 minutes | 2 hours | Immediate |
| P2 (Degraded Performance) | 1 hour | 8 hours | Within 1 hour |
| P3 (Minor Issues) | 4 hours | 24 hours | Next business day |
| P4 (Enhancement Requests) | 1 business day | 1 week | Weekly status |

### 9.4 Communication Channels

**Internal**:
- Slack: #devops-alerts (automated alerts)
- Slack: #a2a-agents (project-specific)
- Email: devops@company.com

**External**:
- Status Page: status.company.com
- Customer Support: support@company.com
- Social Media: @company_status

**Documentation**:
- Internal Wiki: wiki.company.com/a2a-agents
- Runbooks: This SOP document
- Architecture Diagrams: diagrams.company.com/a2a

---

## 10. Appendices

### 10.1 Deployment Scripts Reference

#### Main Scripts
```bash
# Deploy everything (VPC, monitoring, services)
./scripts/deploy.sh

# Validate deployment
./scripts/validate-deployment.sh

# Update services
./scripts/update-services.sh [options]

# Emergency rollback
./scripts/rollback.sh [options]
```

#### Script Options
```bash
# Update scripts
--service <name>     # client|trending-agent|analyzer-agent|host-agent|all
--image-only        # Update Docker images only
--config-only       # Update configuration only
--environment <env>  # dev|staging|prod

# Rollback scripts
--tag <version>     # Specific version to rollback to
--force            # Skip confirmations
--delete           # Delete services instead of rollback
```

### 10.2 Useful AWS Commands

#### Service Management
```bash
# List all App Runner services
aws apprunner list-services --region ${AWS_REGION}

# Get service details
aws apprunner describe-service \
    --service-arn "arn:aws:apprunner:${AWS_REGION}:738983679064:service/${ENVIRONMENT}-client/*" \
    --region ${AWS_REGION}

# Get service logs
aws logs tail "/aws/apprunner/${ENVIRONMENT}-client/application" --follow

# Check VPC connector
aws apprunner list-vpc-connectors --region ${AWS_REGION}
```

#### ECR Management
```bash
# List repositories
aws ecr describe-repositories --region ${AWS_REGION}

# List images in repository
aws ecr list-images --repository-name client --region ${AWS_REGION}

# Get login token for ECR
aws ecr get-login-password --region ${AWS_REGION} | docker login --username AWS --password-stdin 738983679064.dkr.ecr.${AWS_REGION}.amazonaws.com
```

#### CloudFormation Management
```bash
# List stacks
aws cloudformation list-stacks --region ${AWS_REGION}

# Get stack outputs
aws cloudformation describe-stacks \
    --stack-name "${ENVIRONMENT}-a2a-agents-vpc" \
    --region ${AWS_REGION} \
    --query 'Stacks[0].Outputs'

# Delete stack
aws cloudformation delete-stack \
    --stack-name "${ENVIRONMENT}-a2a-agents-vpc" \
    --region ${AWS_REGION}
```

### 10.3 Local Development

#### Docker Commands
```bash
# Build and test individual service
cd trending-agent
docker build -t trending-agent .
docker run -p 10020:10020 -e OPENAI_API_KEY=$OPENAI_API_KEY trending-agent

# Test health check
curl http://localhost:10020/.well-known/agent.json

# Build all services
docker-compose build
docker-compose up -d
```

#### Local Testing
```bash
# Run local test suite
docker-compose --profile test run --rm client

# Test individual endpoints
curl -X POST http://localhost:8080/test/trending \
    -H "Content-Type: application/json" \
    -d '{"message": "test"}'
```

### 10.4 Reference Links

#### AWS Documentation
- [AWS App Runner User Guide](https://docs.aws.amazon.com/apprunner/latest/dg/)
- [App Runner VPC Networking](https://docs.aws.amazon.com/apprunner/latest/dg/network.html)
- [AWS VPC User Guide](https://docs.aws.amazon.com/vpc/latest/userguide/)
- [Amazon ECR User Guide](https://docs.aws.amazon.com/ecr/latest/userguide/)
- [CloudWatch User Guide](https://docs.aws.amazon.com/cloudwatch/latest/monitoring/)

#### Technical Resources
- [Docker Best Practices](https://docs.docker.com/develop/dev-best-practices/)
- [Python 3.11 Documentation](https://docs.python.org/3.11/)
- [A2A Protocol Specification](https://a2a-protocol-docs)
- [FastAPI Documentation](https://fastapi.tiangolo.com/)

#### Internal Resources
- Project Repository: https://github.com/company/a2a-quickstart-template
- Architecture Diagrams: Company Wiki / A2A Agents
- Monitoring Dashboard: AWS CloudWatch Console
- Cost Analysis: AWS Cost Explorer

---

## Document Control

**Version History**:
- **v1.0**: Initial deployment procedures
- **v2.0**: Added VPC isolation, comprehensive monitoring, automated scripts

**Approval**:
- **Approved By**: DevOps Manager
- **Technical Review**: Senior DevOps Engineer
- **Security Review**: Security Team Lead

**Maintenance**:
- **Review Schedule**: Quarterly
- **Next Review**: $(date -d '+3 months' +%Y-%m-%d)
- **Document Owner**: DevOps Team

**Distribution**:
- DevOps Team (Primary)
- Development Team (Reference)
- Operations Team (Reference)
- Security Team (Compliance)
- Management (Executive Summary)

**Change Management**:
- All changes must be reviewed by DevOps Manager
- Critical changes require Security Team approval
- Version control maintained in Git repository
- Change notifications sent to all distribution lists

**Related Documents**:
- AWS Account Security Policy
- Incident Response Procedures
- Data Protection Guidelines
- Change Management Process
