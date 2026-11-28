variable "project" {
  type    = string
  default = "paypulse"
}

variable "location" {
  type    = string
  default = "eastus"
}

variable "acr_name" {
  type        = string
  default     = "paypulseacr"
  description = "Globally unique ACR name (alphanumeric only)"
}

variable "node_vm_size" {
  type    = string
  default = "Standard_B2s"
}

variable "node_count" {
  type    = number
  default = 2
}
