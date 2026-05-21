terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "ap-southeast-1"
}

variable "key_name" {
  description = "Name of an existing EC2 Key Pair in ap-southeast-1 used for SSH access."
  type        = string
}

variable "allowed_public_cidr_blocks" {
  description = "CIDR blocks allowed to access public services such as SSH, HTTP, HTTPS, Kubernetes API, and NodePort."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

locals {
  project_name = "k8s-microservices-cluster"

  common_tags = {
    Project   = local.project_name
    ManagedBy = "Terraform"
  }
}

data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_ami" "rocky_linux_9" {
  most_recent = true
  owners      = ["679593333241"]

  filter {
    name   = "name"
    values = ["Rocky-9-EC2-Base-9.*.x86_64-*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  filter {
    name   = "root-device-type"
    values = ["ebs"]
  }
}

resource "aws_vpc" "k8s" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = merge(local.common_tags, {
    Name = "${local.project_name}-vpc"
  })
}

resource "aws_internet_gateway" "k8s" {
  vpc_id = aws_vpc.k8s.id

  tags = merge(local.common_tags, {
    Name = "${local.project_name}-igw"
  })
}

resource "aws_subnet" "public" {
  count = 2

  vpc_id                  = aws_vpc.k8s.id
  cidr_block              = cidrsubnet(aws_vpc.k8s.cidr_block, 8, count.index + 1)
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = true

  tags = merge(local.common_tags, {
    Name = "${local.project_name}-public-${count.index + 1}"
  })
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.k8s.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.k8s.id
  }

  tags = merge(local.common_tags, {
    Name = "${local.project_name}-public-rt"
  })
}

resource "aws_route_table_association" "public" {
  count = length(aws_subnet.public)

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "k8s" {
  name        = "${local.project_name}-sg"
  description = "Allow SSH, Kubernetes API, HTTP/HTTPS, NodePort, and internal cluster traffic."
  vpc_id      = aws_vpc.k8s.id

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.allowed_public_cidr_blocks
  }

  ingress {
    description = "Kubernetes API"
    from_port   = 6443
    to_port     = 6443
    protocol    = "tcp"
    cidr_blocks = var.allowed_public_cidr_blocks
  }

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = var.allowed_public_cidr_blocks
  }

  ingress {
    description = "HTTPS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = var.allowed_public_cidr_blocks
  }

  ingress {
    description = "Kubernetes NodePort range"
    from_port   = 30000
    to_port     = 32767
    protocol    = "tcp"
    cidr_blocks = var.allowed_public_cidr_blocks
  }

  ingress {
    description = "Internal cluster communication"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
  }

  egress {
    description = "All outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, {
    Name = "${local.project_name}-sg"
  })
}

resource "aws_instance" "master" {
  ami                         = data.aws_ami.rocky_linux_9.id
  instance_type               = "t3.small"
  key_name                    = var.key_name
  subnet_id                   = aws_subnet.public[0].id
  vpc_security_group_ids      = [aws_security_group.k8s.id]
  associate_public_ip_address = true

  tags = merge(local.common_tags, {
    Name = "k8s-master"
    Role = "master"
  })
}

resource "aws_instance" "worker" {
  ami                         = data.aws_ami.rocky_linux_9.id
  instance_type               = "t3.small"
  key_name                    = var.key_name
  subnet_id                   = aws_subnet.public[1].id
  vpc_security_group_ids      = [aws_security_group.k8s.id]
  associate_public_ip_address = true

  tags = merge(local.common_tags, {
    Name = "k8s-worker"
    Role = "worker"
  })
}

output "k8s_master_public_ip" {
  description = "Public IPv4 address of the k8s-master EC2 instance."
  value       = aws_instance.master.public_ip
}

output "k8s_master_private_ip" {
  description = "Private IPv4 address of the k8s-master EC2 instance."
  value       = aws_instance.master.private_ip
}

output "k8s_worker_public_ip" {
  description = "Public IPv4 address of the k8s-worker EC2 instance."
  value       = aws_instance.worker.public_ip
}

output "k8s_worker_private_ip" {
  description = "Private IPv4 address of the k8s-worker EC2 instance."
  value       = aws_instance.worker.private_ip
}
