# AWS development service (paused)

Local development uses [Docker Compose](../docs/local-development.md). The Terraform files and validation workflow are saved with a `.disabled` suffix so Terraform and GitHub Actions ignore them.

For a future AWS rollout, restore the original names of `main.tf.disabled`, `.terraform.lock.hcl.disabled` and [the validation workflow](../.github/workflows/infra.yml.disabled) together. Review the inputs and deployment plan below before applying anything.

The configuration assumes an existing AWS environment. It uses ECS Fargate behind an HTTPS Application Load Balancer. It creates no database, network, domain, registry or credentials.

## Inputs

Supply the region, ECS cluster ARN, VPC ID, private subnet IDs and service security group ID. Allow inbound TCP 8788 only from the load balancer and allow the task to reach PostgreSQL, ECR, CloudWatch Logs and Secrets Manager. Set the HTTPS listener ARN and a dedicated hostname covered by its certificate and DNS.

Use an amd64 Linux ECR image pinned by digest. Supply the execution role ARN and the Secrets Manager ARN containing the serving role's PostgreSQL URL with TLS verification. The execution role needs permission to pull the image, write logs and read that secret. Keep secret values out of Terraform and version control.

## Deployment order

1. Validate with `terraform init -backend=false`, `terraform fmt -check` and `terraform validate` here. These checks need no AWS credentials.
2. Before any deployment, configure protected remote state and review a plan with `enabled=false`. That configuration defines a task and log group. Applying even this initial plan creates resources.
3. Run the same image as a one-off migration job with the argument `migrate` and a separate migration role's database URL. Check the exit status before routing traffic.
4. A reviewed deployment with `enabled=true` adds one service task, an IP target group and a hostname rule on the existing listener. Verify the resulting `health_url` over HTTPS. Repeat the migration check for each new release.

Choosing a host is tracked in [#122](https://github.com/Priyadharshan0903/Foglio/issues/122). No cloud resources are required for local development. See the [local setup](../server/README.md).
