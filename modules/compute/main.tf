# Tier 2: the application instances.
#
# Security group chain, link 2 of 3:
#   ALB -> instances on the application port only.
#
# Both halves of that link are created here. The ingress rule belongs on the
# instance security group and the matching egress rule belongs on the ALB
# security group; creating the egress rule in the alb module instead would need
# the instance security group ID, which would make the two modules reference
# each other and leave Terraform with a cycle it cannot resolve.
#
# There are no SSH keys and no bastion host. Operators reach the instances
# through SSM Session Manager, which needs no inbound rule at all.

data "aws_ssm_parameter" "al2023" {
  count = var.ami_id == null ? 1 : 0

  name = "/aws/service/ami-al2023-latest/al2023-ami-kernel-6.1-${var.ami_architecture}"
}

locals {
  ami_id = var.ami_id != null ? var.ami_id : nonsensitive(data.aws_ssm_parameter.al2023[0].value)

  default_user_data = <<-EOT
    #!/bin/bash
    set -euo pipefail

    # Placeholder workload. Serves a fixed 200 on the application port so the
    # target group can report healthy before a real application exists.
    dnf install -y python3

    cat >/opt/healthz.py <<'PYEOF'
    import http.server, socketserver, socket

    PORT = ${var.app_port}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            body = f"ok from {socket.gethostname()}\n".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    socketserver.TCPServer.allow_reuse_address = True
    with socketserver.TCPServer(("", PORT), Handler) as httpd:
        httpd.serve_forever()
    PYEOF

    cat >/etc/systemd/system/healthz.service <<'UNITEOF'
    [Unit]
    Description=Placeholder application
    After=network-online.target

    [Service]
    ExecStart=/usr/bin/python3 /opt/healthz.py
    Restart=always
    DynamicUser=yes

    [Install]
    WantedBy=multi-user.target
    UNITEOF

    systemctl daemon-reload
    systemctl enable --now healthz.service
  EOT

  user_data = var.user_data != null ? var.user_data : local.default_user_data
}

# --------------------------------------------------------------------------- #
# Security group
# --------------------------------------------------------------------------- #

resource "aws_security_group" "instance" {
  name_prefix = "${var.name}-app-"
  description = "Application tier. Ingress only from the load balancer, egress only to AWS APIs and the database."
  vpc_id      = var.vpc_id

  tags = merge(var.tags, {
    Name = "${var.name}-app"
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "from_alb" {
  security_group_id            = aws_security_group.instance.id
  description                  = "Application traffic from the load balancer"
  referenced_security_group_id = var.alb_security_group_id
  from_port                    = var.app_port
  to_port                      = var.app_port
  ip_protocol                  = "tcp"

  tags = var.tags
}

resource "aws_vpc_security_group_egress_rule" "alb_to_instance" {
  security_group_id            = var.alb_security_group_id
  description                  = "Forward to the application tier on the application port only"
  referenced_security_group_id = aws_security_group.instance.id
  from_port                    = var.app_port
  to_port                      = var.app_port
  ip_protocol                  = "tcp"

  tags = var.tags
}

# Outbound 443 covers SSM Session Manager, package updates and any AWS API the
# workload calls. Replacing it with interface VPC endpoints would remove the
# NAT Gateway dependency, but each endpoint is billed per hour per AZ and on a
# demo account that costs more than the NAT Gateway it replaces.
resource "aws_vpc_security_group_egress_rule" "https_out" {
  security_group_id = aws_security_group.instance.id
  description       = "HTTPS to AWS APIs and package mirrors"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"

  tags = var.tags
}

# --------------------------------------------------------------------------- #
# Instance role
# --------------------------------------------------------------------------- #

data "aws_iam_policy_document" "assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "instance" {
  name_prefix          = "${var.name}-app-"
  assume_role_policy   = data.aws_iam_policy_document.assume.json
  permissions_boundary = var.permissions_boundary_arn

  tags = var.tags
}

# AmazonSSMManagedInstanceCore is the AWS-managed policy that lets Session
# Manager and Patch Manager work. It is the reason this stack ships without an
# SSH key pair or an open port 22.
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "instance" {
  name_prefix = "${var.name}-app-"
  role        = aws_iam_role.instance.name

  tags = var.tags
}

# --------------------------------------------------------------------------- #
# Launch template and Auto Scaling group
# --------------------------------------------------------------------------- #

resource "aws_launch_template" "this" {
  name_prefix   = "${var.name}-app-"
  image_id      = local.ami_id
  instance_type = var.instance_type
  user_data     = base64encode(local.user_data)

  vpc_security_group_ids = [aws_security_group.instance.id]

  iam_instance_profile {
    arn = aws_iam_instance_profile.instance.arn
  }

  monitoring {
    enabled = var.enable_detailed_monitoring
  }

  # IMDSv2 only. IMDSv1 lets any SSRF in the application read the instance
  # role's credentials, and the hop limit of 1 keeps a container on the host
  # from reaching the metadata service.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled"
  }

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = var.root_volume_size
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  tag_specifications {
    resource_type = "instance"

    tags = merge(var.tags, {
      Name = "${var.name}-app"
    })
  }

  tag_specifications {
    resource_type = "volume"

    tags = merge(var.tags, {
      Name = "${var.name}-app"
    })
  }

  tags = var.tags

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_autoscaling_group" "this" {
  name_prefix         = "${var.name}-app-"
  vpc_zone_identifier = var.subnet_ids

  min_size         = var.min_size
  max_size         = var.max_size
  desired_capacity = var.desired_capacity

  # Trust the target group's health check rather than only the EC2 status
  # check, so an instance whose application died is replaced.
  health_check_type         = "ELB"
  health_check_grace_period = var.health_check_grace_period

  target_group_arns = [var.target_group_arn]

  launch_template {
    id      = aws_launch_template.this.id
    version = aws_launch_template.this.latest_version
  }

  # A change to the launch template rolls the fleet instead of waiting for the
  # next manual replacement.
  instance_refresh {
    strategy = "Rolling"

    preferences {
      min_healthy_percentage = 50
      instance_warmup        = var.health_check_grace_period
    }
  }

  dynamic "tag" {
    for_each = merge(var.tags, { Name = "${var.name}-app" })

    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}
