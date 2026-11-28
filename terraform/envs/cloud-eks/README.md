# PayPulse AWS EKS

```bash
cp terraform.tfvars.example terraform.tfvars   # edit as needed; never commit tfvars with secrets
terraform init
terraform plan
terraform apply
aws eks update-kubeconfig --region us-east-1 --name paypulse-eks
```

Destroy when idle:

```bash
terraform destroy
```

Estimated cost while running: roughly $50–150/month depending on region and usage.
