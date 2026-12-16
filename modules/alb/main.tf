# Tier 1: the only internet-facing component.
#
# Security group chain, link 1 of 3:
#   internet -> ALB on 80 and 443 only.
# The egress half of the chain (ALB -> instances on the app port) is created by
# the compute module, because the instance security group does not exist yet at
# this point and a rule in both directions here would make the two modules
# depend on each other.

locals {
  # ALB and target group names use name_prefix so that a replacement can be
  # created before the old one is destroyed. AWS caps the prefix at 6
  # characters and forbids a leading or trailing hyphen.
  lb_name_prefix = trimsuffix(substr(replace(var.name, "/[^a-zA-Z0-9-]/", "-"), 0, 6), "-")
}

resource "aws_security_group" "alb" {
  name_prefix = "${var.name}-alb-"
  description = "Public entry point. Ingress 80/443 from the internet, egress only to the application instances."
  vpc_id      = var.vpc_id

  tags = merge(var.tags, {
    Name = "${var.name}-alb"
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  for_each = toset(var.ingress_cidr_blocks)

  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from ${each.value}"
  cidr_ipv4         = each.value
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"

  tags = var.tags
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  # Public ingress on port 80 is the purpose of an internet-facing load
  # balancer. This and the HTTPS rule are the only security group rules in the
  # whole stack sourced from a CIDR rather than a security group ID. Narrow
  # var.ingress_cidr_blocks to a /32 for a private demo.
  # checkov:skip=CKV_AWS_260: public entry point, by design; see above.
  for_each = toset(var.ingress_cidr_blocks)

  security_group_id = aws_security_group.alb.id
  description       = var.certificate_arn == null ? "HTTP from ${each.value}" : "HTTP from ${each.value}, redirected to HTTPS"
  cidr_ipv4         = each.value
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"

  tags = var.tags
}

resource "aws_lb" "this" {
  # checkov:skip=CKV_AWS_150: deletion protection is on in prod, off in dev so teardown works.
  # checkov:skip=CKV2_AWS_20: port 80 is a 301 to HTTPS whenever certificate_arn is set.
  # checkov:skip=CKV2_AWS_28: no WAF. About USD 5 per web ACL per month plus per-request charges, which is more than the rest of this stack costs. Listed in the README as a production follow-up rather than hidden here.
  name_prefix        = local.lb_name_prefix
  load_balancer_type = "application"
  internal           = false
  subnets            = var.subnet_ids
  security_groups    = [aws_security_group.alb.id]

  idle_timeout               = var.idle_timeout
  enable_deletion_protection = var.deletion_protection

  # Reject requests carrying headers the ALB cannot parse instead of passing
  # them to the application, where they turn into request smuggling.
  drop_invalid_header_fields = true

  dynamic "access_logs" {
    for_each = var.access_logs_bucket == null ? [] : [var.access_logs_bucket]

    content {
      bucket  = access_logs.value
      prefix  = var.access_logs_prefix
      enabled = true
    }
  }

  tags = merge(var.tags, {
    Name = "${var.name}-alb"
  })
}

resource "aws_lb_target_group" "this" {
  # checkov:skip=CKV_AWS_378: TLS terminates at the ALB; the hop to the instances is HTTP inside security-group-restricted private subnets. End-to-end TLS is a README follow-up.
  name_prefix = local.lb_name_prefix
  port        = var.app_port
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "instance"

  deregistration_delay = 30

  health_check {
    enabled             = true
    path                = var.health_check_path
    matcher             = var.health_check_matcher
    protocol            = "HTTP"
    port                = "traffic-port"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }

  tags = merge(var.tags, {
    Name = "${var.name}-tg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# With a certificate: 443 serves, 80 redirects.
# Without one: 80 serves, because a demo account has no domain yet.
resource "aws_lb_listener" "https" {
  count = var.certificate_arn == null ? 0 : 1

  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = var.ssl_policy
  certificate_arn   = var.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }

  tags = var.tags
}

resource "aws_lb_listener" "http" {
  # checkov:skip=CKV_AWS_2: this listener is a 301 to HTTPS whenever certificate_arn is set; it only serves traffic in the certificate-less demo case.
  # checkov:skip=CKV_AWS_103: an HTTP listener has no TLS policy. The HTTPS listener floors at TLS 1.2 via ELBSecurityPolicy-TLS13-1-2-2021-06.
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  dynamic "default_action" {
    for_each = var.certificate_arn == null ? [] : [1]

    content {
      type = "redirect"

      redirect {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }

  # Plain HTTP is only reachable when no ACM certificate has been supplied.
  dynamic "default_action" {
    for_each = var.certificate_arn == null ? [1] : []

    content {
      type             = "forward"
      target_group_arn = aws_lb_target_group.this.arn
    }
  }

  tags = var.tags
}
