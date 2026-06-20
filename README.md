# Multi-region fintech document platform

**AWS reference architecture** · Terraform IaC · SOC 2 + GDPR compliant

---

## What this is

A production-grade, multi-region document storage platform built for a Series A fintech handling financial documents at scale. Designed to meet SOC 2 Type II, GDPR, and PCI DSS readiness requirements while staying right-sized for early-stage operational constraints.

---

## Architecture overview

![Architecture diagram](./docs/architecture.png)

Three AWS regions, each with a distinct role:

| Region | Role | Data |
|--------|------|------|
| `eu-west-1` (Ireland) | Primary — handles all EU traffic | EU documents — writer |
| `eu-central-1` (Frankfurt) | Passive failover — GDPR compliant DR | Aurora replica, S3 mirror |
| `us-east-1` (Virginia) | US users — fully independent stack | US documents only |

---

## Architectural decisions

### 1. GDPR drives region selection, not latency

**Finding:** The client has European customers. GDPR Article 44 restricts personal data transfers outside the EU without an adequacy decision or appropriate safeguards.

**Decision:** `eu-west-1` is the primary region for all EU data. EU documents never replicate to `us-east-1`. The US region operates as a fully independent stack with its own Aurora cluster, S3 bucket, and KMS keys.

**Consequence of getting this wrong:** Fines of up to €20M or 4% of global annual turnover under GDPR Article 83.

---

### 2. Active-passive over active-active for EU failover

**Finding:** The client is a 40-person Series A startup where *"budget is a concern."* Their stated RTO requirement from discovery did not justify the cost of dual-write active-active across regions.

**Decision:** `eu-central-1` runs a passive standby. Aurora Global Database replicates continuously from Ireland with approximately 1 second lag. Route 53 health checks trigger automatic DNS failover in under 60 seconds if `eu-west-1` becomes unhealthy.

**Trade-off acknowledged:** Recovery is not instantaneous. Approximately 60 seconds of downtime on a regional failure. For a Series A fintech, this satisfies SOC 2 availability requirements at a fraction of active-active cost.

**When to revisit:** At Series B or when contractual SLAs drop below 99.95% uptime, evaluate Aurora Global active-active writes.

---

### 3. Frankfurt as the EU failover region, not another Ireland AZ

**Finding:** Multi-AZ within `eu-west-1` protects against AZ failure, not regional failure. A full `eu-west-1` outage (rare but documented in AWS history) requires a second region.

**Decision:** `eu-central-1` (Frankfurt) is the DR region because it satisfies GDPR data residency, is geographically separate from Ireland, and is Aurora Global Database's lowest-latency EU pairing.

---

### 4. ECS Fargate over EC2 for compute

**Finding:** A 40-person startup does not have dedicated platform engineering capacity to manage EC2 fleet patching, AMI updates, and capacity reservation.

**Decision:** ECS Fargate removes server management entirely. Tasks scale at the container level in seconds — important for bursty document upload patterns. Billing is per vCPU-second, cheaper than reserved EC2 at this scale.

**When EC2 wins:** Consistent, predictable high-throughput workloads where reserved instance pricing becomes materially cheaper. Not this client's situation today.

---

### 5. KMS on every storage resource

**Finding:** SOC 2 Type II requires encryption at rest as a mandatory control. GDPR requires appropriate technical measures to protect personal data (Article 32).

**Decision:** A dedicated KMS key (`alias/fintech-docs-prod-eu-west-1-documents`) encrypts all S3 objects and Aurora storage. Key rotation is enabled. The KMS key policy restricts decrypt permissions to the ECS task IAM role only — no other principal can read documents without explicit policy addition.

---

### 6. Presigned URLs for document delivery, not public S3

**Finding:** Financial documents are private and per-user. Caching at CDN edge nodes would expose one user's documents to another.

**Decision:** S3 bucket blocks all public access. CloudFront fronts the API layer for request routing and WAF protection, not document caching. Document access follows this flow:

```
User authenticates via Cognito
  → ECS app verifies document ownership in Aurora
  → ECS generates a presigned S3 URL (15-minute TTL)
  → User fetches document directly from S3 via signed URL
  → URL expires — cannot be reused or shared
```

This means zero documents are cached on edge nodes. Every access is time-limited and tied to an authenticated session.

---

### 7. SQS + Lambda for async document processing

**Finding:** Document ingestion is bursty and processing (virus scanning, OCR, indexing) is time-consuming. Doing this synchronously in the ECS request path would cause timeouts and poor user experience.

**Decision:** Upload completes immediately. ECS publishes a message to SQS. Lambda picks it up asynchronously. A dead letter queue (DLQ) captures failures after 3 attempts. A CloudWatch alarm fires when DLQ depth exceeds zero — operations team investigates.

**Why this matters for SOC 2:** The DLQ + alarm pattern satisfies the availability and incident response controls auditors look for.

---

### 8. S3 lifecycle policy for financial document retention

**Finding:** Financial documents have a legally mandated retention period. Storing everything on S3 Standard indefinitely is expensive and unnecessary.

**Decision:**
- Days 0–365: S3 Standard (active access)
- Day 365+: Transition to S3 Glacier (archival, rarely accessed)
- Day 2,555 (7 years): Permanent deletion

Seven years maps to standard financial record retention requirements in most jurisdictions. This is configurable via the `s3_document_retention_days` variable.

---

### 9. Aurora over RDS PostgreSQL

**Finding:** The client needs multi-region replication with minimal operational overhead and fast failover.

**Decision:** Aurora Global Database provides cross-region replication with approximately 1 second lag and a promoted replica RTO of under 60 seconds — impossible to achieve with standard RDS read replicas. Aurora's storage auto-scales up to 128TB, eliminating capacity planning overhead for the engineering team.

---

### 10. SOC 2 before PCI DSS

**Finding:** During discovery, the client confirmed SOC 2 Type II is a hard requirement for the next funding round. PCI DSS applicability depends on whether they store, process, or transmit cardholder data directly — which requires verification.

**Decision:** Architecture is built to SOC 2 readiness first. PCI DSS scope assessment is a separate engagement. Key SOC 2 controls addressed in this architecture:

| Control | Implementation |
|---------|---------------|
| Encryption at rest | KMS on S3 + Aurora |
| Encryption in transit | TLS 1.3 enforced on ALB, HTTPS-only S3 policy |
| Access control | IAM least-privilege, Cognito user pools |
| Audit logging | CloudTrail, CloudWatch, Aurora log exports |
| Availability | Multi-AZ Aurora, ECS auto-scaling, Route 53 failover |
| Incident response | DLQ alarms, CloudWatch alerting |

---

## Repository structure

```
terraform/
├── providers.tf                    # Multi-region AWS provider config
├── variables.tf                    # Global input variables
├── modules/
│   ├── networking/                 # VPC, subnets, NAT, security groups
│   ├── security/                   # KMS, IAM roles for ECS + Lambda
│   ├── storage/                    # S3 + Aurora Global Database
│   ├── compute/                    # ECS Fargate, ALB, auto-scaling
│   └── messaging/                  # SQS, DLQ, Lambda processor
└── environments/
    ├── eu-west-1/                  # Primary EU region
    ├── eu-central-1/               # Passive failover (GDPR compliant)
    └── us-east-1/                  # US region — separate data boundary
```

---

## Deployment order

Order matters. `eu-central-1` joins the Aurora Global cluster created by `eu-west-1`.

```bash
# 1. Deploy primary region first
cd environments/eu-west-1
terraform init
terraform plan
terraform apply

# 2. Capture outputs needed by failover region
export GLOBAL_CLUSTER_ID=$(terraform output -raw global_cluster_id)
export PRIMARY_S3_ARN=$(terraform output -raw s3_bucket_arn)

# 3. Deploy passive failover
cd ../eu-central-1
terraform init
terraform apply \
  -var="global_cluster_id=$GLOBAL_CLUSTER_ID" \
  -var="primary_s3_bucket_arn=$PRIMARY_S3_ARN"

# 4. Deploy US region independently
cd ../us-east-1
terraform init
terraform apply
```

---

## Cost estimate (prod, eu-west-1)

| Service | Configuration | Monthly est. |
|---------|--------------|-------------|
| ECS Fargate | 2 tasks × 0.5 vCPU × 1GB | ~$30 |
| Aurora Global | 2× db.t4g.medium | ~$130 |
| S3 Standard | 200k docs × ~500KB avg | ~$5 |
| ALB | 1 ALB + LCU | ~$20 |
| NAT Gateway | 3× (one per AZ) | ~$100 |
| CloudWatch | Logs + metrics | ~$15 |
| KMS | 1 key + API calls | ~$5 |
| **Total EU primary** | | **~$305/month** |
| eu-central-1 standby | Reduced capacity | ~$180/month |
| us-east-1 | Full stack | ~$305/month |
| **Total all regions** | | **~$790/month** |

*Estimates based on AWS pricing as of June 2026. NAT Gateway is the largest cost driver at this scale — at higher traffic volumes, consider AWS PrivateLink for internal service communication.*

---

## What this does not cover

Being explicit about scope boundaries is part of professional SA practice.

- **Container image build + push pipeline** — CI/CD is out of scope. ECR repository and GitHub Actions workflow are a separate deliverable.
- **Cognito user pool configuration** — user pool, app clients, and identity pool require application-level decisions beyond infrastructure scope.
- **PCI DSS scoping** — requires a Qualified Security Assessor (QSA) review of cardholder data flows before architecture changes.
- **WAF rules** — ALB is fronted by CloudFront with WAF enabled. Specific WAF rule groups (OWASP, rate limiting, geo-blocking) require a separate security review.
- **DNS configuration** — Route 53 hosted zone and record sets are not included. Domain ownership assumed.

---

## Skills demonstrated

- Multi-region AWS architecture design
- GDPR-compliant data residency enforcement
- SOC 2 Type II control mapping
- Infrastructure as Code (Terraform) — modular, environment-separated
- Aurora Global Database cross-region replication
- ECS Fargate serverless compute
- Least-privilege IAM design
- Async document processing pattern (SQS + Lambda + DLQ)

---

*Built as part of an independent solutions architect portfolio. Scenario based on a fintech discovery engagement simulation.*
