# PayPulse Azure AKS

```bash
cp terraform.tfvars.example terraform.tfvars   # set a unique acr_name; never commit secrets
terraform init
terraform plan
terraform apply
az aks get-credentials --resource-group paypulse-rg --name paypulse-aks
```

Destroy when idle:

```bash
terraform destroy
```

Run **one cloud at a time** with EKS to control cost.
