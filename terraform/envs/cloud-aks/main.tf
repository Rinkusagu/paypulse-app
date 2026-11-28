terraform {
  required_version = ">= 1.5.0"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.100"
    }
  }
}

provider "azurerm" {
  features {}
}

resource "azurerm_resource_group" "this" {
  name     = "${var.project}-rg"
  location = var.location
}

module "network" {
  source              = "../../modules/azure/network"
  name                = var.project
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
}

module "acr" {
  source              = "../../modules/azure/acr"
  name                = var.acr_name
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
}

module "aks" {
  source              = "../../modules/azure/aks"
  name                = "${var.project}-aks"
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = var.project
  subnet_id           = module.network.aks_subnet_id
  node_vm_size        = var.node_vm_size
  node_count          = var.node_count
  acr_id              = module.acr.id
}

output "resource_group" { value = azurerm_resource_group.this.name }
output "aks_name" { value = module.aks.cluster_name }
output "acr_login_server" { value = module.acr.login_server }
output "configure_kubectl" {
  value = "az aks get-credentials --resource-group ${azurerm_resource_group.this.name} --name ${module.aks.cluster_name}"
}
