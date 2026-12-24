# Development service on an existing private ECS network with an HTTPS ALB.
# Database credentials stay in Secrets Manager, outside Terraform state.
terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "region" { type = string }
variable "vpc_id" { type = string }
variable "private_subnet_ids" { type = list(string) }
variable "service_security_group_id" { type = string }
variable "cluster_arn" { type = string }
variable "execution_role_arn" { type = string }
variable "database_url_secret_arn" { type = string }
variable "https_listener_arn" { type = string }
variable "hostname" { type = string }
variable "image" {
  type        = string
  description = "Immutable ECR image URI including its sha256 digest."
  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.image))
    error_message = "Deploy an image pinned by digest."
  }
}

variable "enabled" {
  type        = bool
  description = "Enable routing and one task only after the migration job succeeds."
  default     = false
}

provider "aws" {
  region = var.region
}

locals {
  name = "foglio-team-dev"
  port = 8788
}

resource "aws_cloudwatch_log_group" "api" {
  name              = "/ecs/${local.name}"
  retention_in_days = 14
}

resource "aws_ecs_task_definition" "api" {
  family                   = local.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = var.execution_role_arn
  container_definitions = jsonencode([{
    name         = "api"
    image        = var.image
    essential    = true
    portMappings = [{ containerPort = local.port }]
    secrets      = [{ name = "DATABASE_URL", valueFrom = var.database_url_secret_arn }]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.api.name
        awslogs-region        = var.region
        awslogs-stream-prefix = "api"
      }
    }
  }])
}

resource "aws_lb_target_group" "api" {
  count       = var.enabled ? 1 : 0
  name        = local.name
  vpc_id      = var.vpc_id
  port        = local.port
  protocol    = "HTTP"
  target_type = "ip"
  health_check {
    path    = "/healthz"
    matcher = "200"
  }
}

resource "aws_lb_listener_rule" "api" {
  count        = var.enabled ? 1 : 0
  listener_arn = var.https_listener_arn
  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api[0].arn
  }
  condition {
    host_header { values = [var.hostname] }
  }
}

resource "aws_ecs_service" "api" {
  count           = var.enabled ? 1 : 0
  name            = local.name
  cluster         = var.cluster_arn
  task_definition = aws_ecs_task_definition.api.arn
  desired_count   = 1
  launch_type     = "FARGATE"
  depends_on      = [aws_lb_listener_rule.api]
  network_configuration {
    subnets          = var.private_subnet_ids
    security_groups  = [var.service_security_group_id]
    assign_public_ip = false
  }
  load_balancer {
    target_group_arn = aws_lb_target_group.api[0].arn
    container_name   = "api"
    container_port   = local.port
  }
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }
}

output "task_definition" {
  value = aws_ecs_task_definition.api.arn
}

output "health_url" {
  value = var.enabled ? "https://${var.hostname}/healthz" : null
}
