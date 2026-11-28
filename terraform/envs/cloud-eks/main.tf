terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.40"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

module "vpc" {
  source = "../../modules/aws/vpc"
  name   = "${var.project}-vpc"
  cidr   = var.vpc_cidr
  azs    = var.availability_zones
}

module "ecr" {
  source = "../../modules/aws/ecr"
  repository_names = [
    "paypulse/payment-api",
    "paypulse/ledger-worker",
    "paypulse/web",
  ]
}

module "eks" {
  source             = "../../modules/aws/eks"
  cluster_name       = "${var.project}-eks"
  vpc_id             = module.vpc.vpc_id
  subnet_ids         = concat(module.vpc.private_subnet_ids, module.vpc.public_subnet_ids)
  node_instance_types = var.node_instance_types
  desired_size       = var.node_desired_size
}

output "eks_cluster_name" { value = module.eks.cluster_name }
output "ecr_urls" { value = module.ecr.repository_urls }
output "configure_kubectl" {
  value = "aws eks update-kubeconfig --region ${var.aws_region} --name ${module.eks.cluster_name}"
}
